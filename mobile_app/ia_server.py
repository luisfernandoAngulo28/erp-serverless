"""
Servidor FastAPI para exponer el modelo Gemma 2B via HTTP REST.
La app Flutter se conecta a este endpoint para inferencia.

Instalar:
    pip install fastapi uvicorn llama-cpp-python

Correr:
    uvicorn ia_server:app --host 0.0.0.0 --port 8000 --reload

Desde emulador Android → acceder como http://10.0.2.2:8000
Desde dispositivo físico → usar la IP local de tu PC (ej: http://192.168.1.X:8000)
"""

from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel
from llama_cpp import Llama
import os
import json

# ── Configuración ─────────────────────────────────────────────────────────────
# Ruta absoluta al modelo .gguf
MODEL_PATH = os.getenv(
    "MODEL_PATH",
    r"D:\Universidad\Topicos\topicos mayo\Proyecto Modelo\gemma-2-2b-it-Q4_K_M.gguf"
)

# GBNF es opcional: si no existe, el servidor corre sin gramática estructurada
# (el modelo igualmente genera JSON por el few-shot learning en el prompt)
GRAMMAR_PATH = os.getenv(
    "GRAMMAR_PATH",
    r"D:\Universidad\Topicos\topicos mayo\Proyecto Modelo\gramatica.gbnf"
)

# ── Cargar gramática si existe ────────────────────────────────────────────────
GRAMMAR_STR = None
try:
    with open(GRAMMAR_PATH, "r", encoding="utf-8") as f:
        GRAMMAR_STR = f.read()
    print(f"✅ Gramática GBNF cargada: {GRAMMAR_PATH}")
except FileNotFoundError:
    print(f"⚠️  Gramática GBNF no encontrada en: {GRAMMAR_PATH}")
    print("    El servidor correrá sin gramática (el prompt few-shot guía al modelo).")
except Exception as e:
    print(f"⚠️  Error cargando gramática: {e}")

app = FastAPI(
    title="ERP IA Server",
    description="Servidor de inferencia Gemma 2B para ERP Serverless",
    version="2.0.0"
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)

# ── System Prompt ─────────────────────────────────────────────────────────────
SYSTEM = (
    "Eres un asistente de un sistema ERP. "
    "Módulos disponibles: cliente, producto, inventario, compra, venta. "
    "Acciones disponibles: "
    "crear_cliente, listar_clientes, eliminar_cliente, "
    "crear_producto, listar_productos, actualizar_precio, eliminar_producto, "
    "actualizar_stock, consultar_stock, "
    "registrar_compra, listar_compras, "
    "registrar_venta, listar_ventas. "
    "Responde SOLO con un JSON válido usando el formato: "
    '[{"tool":"...", "action":"...", "payload":{...}}]. '
    "Sin texto adicional."
)

REACT_SYSTEM = (
    "Eres un agente ERP con acceso a herramientas (Tool Binding). "
    "Tu trabajo es leer la instrucción del usuario y ejecutar las acciones necesarias UNA POR UNA. "
    "RESPONDE SOLO con un objeto JSON por turno. Cero texto adicional. "
    'Ejemplo: {"tool":"cliente","action":"crear","payload":{"nombre":"Juan","apellido":"Perez"}} '
    'Cuando termines todo: {"tool":"finalizado","action":"ninguna","payload":{}}'
)

# ── Cargar modelo al inicio ───────────────────────────────────────────────────
print(f"🔄 Cargando modelo desde: {MODEL_PATH}")
try:
    llm = Llama(model_path=MODEL_PATH, verbose=False, n_ctx=2048)
    print("✅ Modelo cargado correctamente")
except Exception as e:
    print(f"❌ Error cargando modelo: {e}")
    llm = None


# ── Schemas ───────────────────────────────────────────────────────────────────
class PromptRequest(BaseModel):
    texto: str


class ReActRequest(BaseModel):
    historial: str  # Prompt completo del bucle ReAct


class InferResponse(BaseModel):
    texto: str
    resultado: dict | list


# ── Helpers ───────────────────────────────────────────────────────────────────
def _llamar_modelo(prompt: str, max_tokens: int = 256) -> str:
    """Llama al modelo con o sin gramática según disponibilidad."""
    if llm is None:
        raise HTTPException(status_code=503, detail="Modelo no cargado")

    kwargs = {"max_tokens": max_tokens, "temperature": 0.05}

    if GRAMMAR_STR:
        try:
            from llama_cpp import LlamaGrammar
            kwargs["grammar"] = LlamaGrammar.from_string(GRAMMAR_STR)
        except Exception:
            pass  # Continúa sin gramática si hay error

    response = llm(prompt, **kwargs)
    return response["choices"][0]["text"].strip()


def _construir_prompt_gemma(sistema: str, texto: str) -> str:
    """Construye el prompt en formato chat de Gemma."""
    return (
        f"<start_of_turn>user\n{sistema}\n\nTexto: {texto}<end_of_turn>\n"
        f"<start_of_turn>model\n"
    )


# ── Endpoints ─────────────────────────────────────────────────────────────────
@app.get("/health")
def health():
    return {
        "status": "ok",
        "modelo": "gemma-2-2b-it-Q4_K_M",
        "gramatica_cargada": GRAMMAR_STR is not None,
        "modelo_cargado": llm is not None,
    }


@app.post("/inferir")
def inferir(req: PromptRequest):
    """Endpoint principal: convierte texto natural a Tool Action JSON."""
    if not req.texto.strip():
        raise HTTPException(status_code=400, detail="El texto no puede estar vacío")

    prompt = _construir_prompt_gemma(SYSTEM, req.texto)
    json_text = _llamar_modelo(prompt, max_tokens=300)

    # Extraer JSON del texto generado
    json_str = _extraer_json(json_text)

    try:
        resultado = json.loads(json_str)
        # Normalizar a lista
        if isinstance(resultado, dict):
            resultado = [resultado]
        return {"texto": req.texto, "resultado": resultado}
    except json.JSONDecodeError:
        raise HTTPException(
            status_code=500,
            detail=f"El modelo generó JSON inválido: {json_text}"
        )


@app.post("/inferir/react")
def inferir_react(req: ReActRequest):
    """
    Endpoint para el bucle ReAct: recibe el historial completo y retorna
    la siguiente acción JSON que el modelo decide ejecutar.

    El historial incluye: system prompt + instrucción usuario + observaciones previas.
    """
    if not req.historial.strip():
        raise HTTPException(status_code=400, detail="El historial no puede estar vacío")

    json_text = _llamar_modelo(req.historial, max_tokens=256)
    json_str = _extraer_json(json_text)

    try:
        action = json.loads(json_str)
        return {"action": action, "raw": json_text}
    except json.JSONDecodeError:
        return {"action": {"tool": "desconocido", "action": "ninguna", "payload": {}}, "raw": json_text}


@app.post("/inferir/batch")
def inferir_batch(prompts: list[str]):
    """Enviar múltiples prompts en una sola llamada."""
    resultados = []
    for texto in prompts:
        prompt = _construir_prompt_gemma(SYSTEM, texto)
        try:
            raw = _llamar_modelo(prompt, max_tokens=300)
            json_str = _extraer_json(raw)
            resultado = json.loads(json_str)
            if isinstance(resultado, dict):
                resultado = [resultado]
            resultados.append({"texto": texto, "resultado": resultado, "ok": True})
        except Exception as e:
            resultados.append({"texto": texto, "error": str(e), "ok": False})
    return {"resultados": resultados, "total": len(resultados)}


# ── Helper extracción JSON ────────────────────────────────────────────────────
def _extraer_json(texto: str) -> str:
    """Extrae el primer bloque JSON válido del texto generado por el modelo."""
    texto = texto.strip()

    # Intentar parsear directamente
    try:
        json.loads(texto)
        return texto
    except json.JSONDecodeError:
        pass

    # Buscar array JSON primero
    start = texto.find("[")
    end = texto.rfind("]")
    if start != -1 and end != -1 and end > start:
        candidato = texto[start:end + 1]
        try:
            json.loads(candidato)
            return candidato
        except json.JSONDecodeError:
            pass

    # Buscar objeto JSON
    start = texto.find("{")
    end = texto.rfind("}")
    if start != -1 and end != -1 and end > start:
        candidato = texto[start:end + 1]
        try:
            json.loads(candidato)
            return candidato
        except json.JSONDecodeError:
            pass

    return texto  # Retornar tal cual — el caller manejará el error
