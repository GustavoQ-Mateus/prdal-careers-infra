import base64
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field

ARGUMENTOS_PADRAO_DO_SERVIDOR = {"x-queue-type": "classic"}


@dataclass(frozen=True, slots=True)
class Exchange:
    nome: str
    tipo: str
    duravel: bool = True


@dataclass(frozen=True, slots=True)
class Fila:
    nome: str
    argumentos: dict[str, object] = field(default_factory=dict)
    duravel: bool = True


@dataclass(frozen=True, slots=True)
class Ligacao:
    exchange: str
    fila: str
    chave: str


class TopologiaDivergente(Exception):
    pass


class ClienteGestao:
    def __init__(self, url_base: str, usuario: str, senha: str, vhost: str) -> None:
        self._url_base = url_base.rstrip("/")
        credencial = base64.b64encode(f"{usuario}:{senha}".encode()).decode()
        self._cabecalhos = {"Authorization": f"Basic {credencial}", "Content-Type": "application/json"}
        self._vhost = urllib.parse.quote(vhost, safe="")

    def ler(self, recurso: str, nome: str) -> dict[str, object] | None:
        try:
            return self._chamar("GET", f"/api/{recurso}/{self._vhost}/{urllib.parse.quote(nome, safe='')}")
        except urllib.error.HTTPError as erro:
            if erro.code == 404:
                return None
            raise

    def criar(self, recurso: str, nome: str, corpo: dict[str, object]) -> None:
        self._chamar("PUT", f"/api/{recurso}/{self._vhost}/{urllib.parse.quote(nome, safe='')}", corpo)

    def ligacoes(self, exchange: str, fila: str) -> list[dict[str, object]]:
        caminho = f"/api/bindings/{self._vhost}/e/{exchange}/q/{fila}"
        resposta = self._chamar("GET", caminho)
        return resposta if isinstance(resposta, list) else []

    def ligar(self, exchange: str, fila: str, chave: str) -> None:
        self._chamar("POST", f"/api/bindings/{self._vhost}/e/{exchange}/q/{fila}", {"routing_key": chave})

    def _chamar(self, metodo: str, caminho: str, corpo: dict[str, object] | None = None):  # type: ignore[no-untyped-def]
        dados = json.dumps(corpo).encode() if corpo is not None else None
        pedido = urllib.request.Request(self._url_base + caminho, data=dados, method=metodo, headers=self._cabecalhos)
        with urllib.request.urlopen(pedido, timeout=10) as resposta:
            conteudo = resposta.read()
            return json.loads(conteudo) if conteudo else None


def montar_topologia(maximo_tentativas: int) -> tuple[list[Exchange], list[Fila], list[Ligacao]]:
    exchanges = [
        Exchange("prdal.jobs", "direct"),
        Exchange("prdal.jobs.dlx", "direct"),
        Exchange("prdal.eventos", "topic"),
        Exchange("prdal.eventos.dlx", "direct"),
        Exchange("prdal.demo.sinais", "fanout", duravel=False),
    ]
    filas = [
        Fila("prdal.jobs", _argumentos_quorum(maximo_tentativas, "prdal.jobs.dlx", "prdal.jobs.dlq")),
        Fila("prdal.jobs.dlq"),
        Fila(
            "prdal.eventos.conversa",
            _argumentos_quorum(maximo_tentativas, "prdal.eventos.dlx", "prdal.eventos.conversa.dlq"),
        ),
        Fila("prdal.eventos.conversa.dlq"),
        Fila(
            "prdal.eventos.webhook",
            _argumentos_quorum(maximo_tentativas, "prdal.eventos.dlx", "prdal.eventos.webhook.dlq"),
        ),
        Fila("prdal.eventos.webhook.dlq"),
    ]
    ligacoes = [
        Ligacao("prdal.jobs", "prdal.jobs", "prdal.jobs"),
        Ligacao("prdal.jobs.dlx", "prdal.jobs.dlq", "prdal.jobs.dlq"),
        Ligacao("prdal.eventos", "prdal.eventos.conversa", "curriculo.gerado"),
        Ligacao("prdal.eventos", "prdal.eventos.webhook", "curriculo.gerado"),
        Ligacao("prdal.eventos.dlx", "prdal.eventos.conversa.dlq", "prdal.eventos.conversa.dlq"),
        Ligacao("prdal.eventos.dlx", "prdal.eventos.webhook.dlq", "prdal.eventos.webhook.dlq"),
    ]
    return exchanges, filas, ligacoes


def aplicar(cliente: ClienteGestao, maximo_tentativas: int) -> None:
    exchanges, filas, ligacoes = montar_topologia(maximo_tentativas)
    for exchange in exchanges:
        _garantir_exchange(cliente, exchange)
    for fila in filas:
        _garantir_fila(cliente, fila)
    for ligacao in ligacoes:
        _garantir_ligacao(cliente, ligacao)


def _argumentos_quorum(maximo_tentativas: int, dlx: str, dlq: str) -> dict[str, object]:
    return {
        "x-queue-type": "quorum",
        "x-delivery-limit": maximo_tentativas,
        "x-dead-letter-exchange": dlx,
        "x-dead-letter-routing-key": dlq,
    }


def _garantir_exchange(cliente: ClienteGestao, exchange: Exchange) -> None:
    atual = cliente.ler("exchanges", exchange.nome)
    if atual is None:
        cliente.criar("exchanges", exchange.nome, {"type": exchange.tipo, "durable": exchange.duravel})
        print(f"exchange {exchange.nome}: criada ({exchange.tipo}, duravel={exchange.duravel})")
        return
    if atual.get("type") != exchange.tipo or atual.get("durable") != exchange.duravel:
        raise TopologiaDivergente(
            f"exchange {exchange.nome} ja existe como type={atual.get('type')} durable={atual.get('durable')}, "
            f"esperado type={exchange.tipo} durable={exchange.duravel}. Nada foi apagado; remova manualmente."
        )
    print(f"exchange {exchange.nome}: ja existe, igual")


def _garantir_fila(cliente: ClienteGestao, fila: Fila) -> None:
    atual = cliente.ler("queues", fila.nome)
    if atual is None:
        cliente.criar("queues", fila.nome, {"durable": fila.duravel, "arguments": fila.argumentos})
        print(f"fila {fila.nome}: criada {json.dumps(fila.argumentos, sort_keys=True)}")
        return
    argumentos_atuais = _sem_padroes(atual.get("arguments") or {})
    if argumentos_atuais != _sem_padroes(fila.argumentos) or atual.get("durable") != fila.duravel:
        raise TopologiaDivergente(
            f"fila {fila.nome} ja existe com durable={atual.get('durable')} argumentos="
            f"{json.dumps(argumentos_atuais, sort_keys=True)}, esperado durable={fila.duravel} argumentos="
            f"{json.dumps(fila.argumentos, sort_keys=True)}. Nada foi apagado; remova manualmente."
        )
    print(f"fila {fila.nome}: ja existe, igual")


def _sem_padroes(argumentos: dict[str, object]) -> dict[str, object]:
    return {chave: valor for chave, valor in argumentos.items() if ARGUMENTOS_PADRAO_DO_SERVIDOR.get(chave) != valor}


def _garantir_ligacao(cliente: ClienteGestao, ligacao: Ligacao) -> None:
    existentes = cliente.ligacoes(ligacao.exchange, ligacao.fila)
    if any(item.get("routing_key") == ligacao.chave for item in existentes):
        print(f"ligacao {ligacao.exchange} -> {ligacao.fila} [{ligacao.chave}]: ja existe")
        return
    cliente.ligar(ligacao.exchange, ligacao.fila, ligacao.chave)
    print(f"ligacao {ligacao.exchange} -> {ligacao.fila} [{ligacao.chave}]: criada")


def main() -> int:
    cliente = ClienteGestao(
        os.environ.get("RABBITMQ_GESTAO_URL", "http://localhost:15672"),
        os.environ["RABBITMQ_USUARIO"],
        os.environ["RABBITMQ_SENHA"],
        os.environ.get("RABBITMQ_VHOST", "/"),
    )
    try:
        aplicar(cliente, int(os.environ.get("WORKER_MAX_TENTATIVAS", "3")))
    except TopologiaDivergente as erro:
        print(f"erro: {erro}", file=sys.stderr)
        return 1
    print("topologia ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
