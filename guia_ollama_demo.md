# 🤖 Guía de Estudio: Rol de Ollama en la App ERP

---

## ¿Qué es Ollama?

Ollama es un programa que convierte tu PC en un **servidor de IA privado**.
Carga el modelo Gemma 2B (archivo `.gguf`) en memoria RAM y expone una API REST
en el puerto `11434`. La app Flutter le pregunta por WiFi: *"¿qué significa este texto?"*
y Gemma responde con JSON estructurado.

---

## Los DOS Cerebros de la App

```
┌─────────────────────────────────┐    ┌──────────────────────────────────┐
│  CEREBRO 1: LocalNlpService     │    │  CEREBRO 2: Ollama + Gemma 2B    │
│  (Dart — dentro del APK)        │    │  (en tu PC — fuera del APK)      │
├─────────────────────────────────┤    ├──────────────────────────────────┤
│ ✅ Siempre funciona             │    │ ⚠️ Solo si haces: ollama serve   │
│ ✅ Instantáneo (0 ms)           │    │ ⏱️ Tarda 10-15 segundos          │
│ ✅ Sin internet ni PC           │    │ 📡 Necesita WiFi al mismo PC     │
│ ✅ 100% predecible              │    │ 🎲 Más flexible                  │
│ ❌ Solo frases programadas      │    │ ✅ Entiende lenguaje libre        │
└─────────────────────────────────┘    └──────────────────────────────────┘
```

---

## Flujo según el Modo Activo

```
ia_service.dart
      │
      ├─ modoActivo = IaMode.local  ← BOTÓN "Local" en la app
      │      │
      │      └─→ LocalNlpService.parsearAJson()
      │              • Corre en el celular
      │              • Regex + reglas Dart
      │              • NO necesita internet para el NLP
      │              • SÍ necesita internet para escribir en AWS
      │
      └─ modoActivo = IaMode.ollama  ← BOTÓN "Ollama" en la app
             │
             └─→ POST http://192.168.0.7:11434/api/generate
                     • Llama a Gemma en tu PC
                     • NECESITA ollama serve corriendo
                     • Celular y PC deben estar en el mismo WiFi
```

---

## ¿Cuándo NECESITAS hacer `ollama serve`?

| Situación | ¿Necesitas ollama serve? |
|---|---|
| Usar la app en modo **Local** | ❌ NO |
| Crear productos, ventas, clientes básicos | ❌ NO |
| Usar la app en modo **Ollama** | ✅ SÍ |
| Mostrar el modelo Gemma procesando texto | ✅ SÍ |
| Demo al profesor del modelo de IA real | ✅ SÍ |

---

## Comandos para iniciar Ollama

```powershell
# Paso 1: Configurar para aceptar conexiones externas (celular)
$env:OLLAMA_HOST = "0.0.0.0:11434"

# Paso 2: Iniciar el servidor (dejar esta consola ABIERTA siempre)
ollama serve

# Verificar que el modelo está cargado
ollama list
# Debe aparecer: gemma-erp:latest
```

---

## ⚠️ ALERTA IMPORTANTE: Hotspot del Celular para la Presentación

### La idea:
> Compartir internet del celular a la PC mediante hotspot para que Ollama funcione.

### El problema que DEBES saber:

Cuando el celular crea un **punto de acceso (hotspot)**:
- El celular pasa a ser el **router**
- La PC obtiene una **IP nueva** (ej: `192.168.43.X`)
- La IP de tu PC **ya NO será `192.168.0.7`**
- La app tiene hardcodeada `192.168.0.7` → **NO podrá conectar a Ollama**

### La solución:

**Paso 1:** Activa el hotspot del celular y conecta la PC a él

**Paso 2:** En la PC, busca la nueva IP:
```powershell
ipconfig | findstr "IPv4"
```
Busca la línea del adaptador WiFi → anota la nueva IP (ej: `192.168.43.105`)

**Paso 3:** Actualiza `api_config.dart`:
```dart
// Cambia esta línea:
static const String IA_URL_LOCAL = 'http://192.168.0.7:11434';

// Por la nueva IP del hotspot:
static const String IA_URL_LOCAL = 'http://192.168.43.105:11434';
```

**Paso 4:** Recompila el APK:
```powershell
cd D:\Universidad\Topicos\serverless\erp-serverless\mobile_app
flutter build apk --debug
```

**Paso 5:** Reinstala el APK en el celular

---

## Estrategia Recomendada para la Presentación

### Opción A — Sin complicaciones (RECOMENDADA) ✅

```
Celular conectado al WiFi del aula/universidad
PC conectada al mismo WiFi del aula/universidad
→ Misma red → funciona directamente
→ Solo verificar IP si cambia
```

### Opción B — Hotspot del celular ⚠️

```
Celular crea hotspot
PC se conecta al hotspot del celular
→ Funciona pero requiere:
   1. Recompilar APK con nueva IP
   2. Reinstalar en el celular
   3. Ollama serve en la PC con esa red
```

### Opción C — Solo modo LOCAL (más segura para el jueves) ✅✅

```
Sin Ollama, sin hotspot, sin complicaciones
La app en modo LOCAL funciona con CUALQUIER WiFi
Solo necesita internet para llegar a AWS
→ Cumple el requisito: "lenguaje natural → inserción en ERP"
```

---

## Resumen de una frase

> **Ollama** es opcional para el jueves. El modo **Local** (Dart) ya cumple el
> requisito del profesor: *"instrucción en lenguaje natural → filas en el ERP"*.
> Ollama es el "bonus" para mostrar el modelo Gemma real procesando texto libre.

---

## Checklist para el Día de la Presentación

- [ ] Celular y PC en el **mismo WiFi** (o decidir usar hotspot)
- [ ] Si usas hotspot → recompilar APK con nueva IP
- [ ] `ollama serve` corriendo (si vas a mostrar modo Gemma)
- [ ] AWS API Gateway respondiendo → probar `GET /productos` en Postman
- [ ] APK instalado en el celular
- [ ] Modo **Local** activado en la app (botón verde)
- [ ] Tener productos y clientes ya creados en DynamoDB para demo rápida

---

## Script de Demo — En Este Orden

```
1. "Listar todos los productos"          → muestra datos ya en DynamoDB
2. "Crear producto cafe precio Bs 25 stock 80"  → inserta en tiempo real
3. "Registrar cliente Ana Garcia"        → inserta cliente
4. "Registrar cliente Ana Garcia y registrar venta de cafe 5 unidades a 25 bolivianos"
                                         → multi-acción: cliente + venta
5. "Listar todas las ventas"             → muestra la venta recién creada
```

> 💡 **Tip:** Haz el paso 1 primero para que el profesor vea que ya hay datos reales
> en DynamoDB antes de la demo en vivo.
