import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../../main.dart' show globalIaService;
import '../../models/ia_message.dart';
import '../../services/ia_service.dart';
import '../../services/on_device_llm_service.dart';
import '../../services/tool_action_executor.dart';
import '../../services/whisper_service.dart';

class IaChatScreen extends StatefulWidget {
  const IaChatScreen({super.key});

  @override
  State<IaChatScreen> createState() => _IaChatScreenState();
}

class _IaChatScreenState extends State<IaChatScreen> {
  // Usa la instancia global precargada en main.dart para que el prewarm
  // iniciado al arrancar la app beneficie también a esta pantalla.
  IaService get _service => globalIaService;
  final _executor = ToolActionExecutor();
  final _ctrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final List<IaMessage> _messages = [];
  bool _iaOnline = false;
  bool _checkingHealth = true;
  bool _cargando = false;

  // ── Estado del modelo on-device ──────────────────────────────────────────────
  bool _modeloListo = false;          // true si el GGUF es accesible
  bool _modeloCargando = false;       // true mientras se detecta o copia
  bool _detectando = false;           // true durante auto-detección
  double _progresoCopia = 0.0;        // progreso de copia [0.0 - 1.0]

  // ── Fallback: cuando llama_cpp_dart falla (libmtmd.so) ──────────────────────
  bool _fallbackActivo = false;       // true si on-device falló → usando Parser

  // ── Voz nativa (speech_to_text) ──────────────────────────────────────────
  bool _vozEnviada = false; // guard síncrono contra doble-disparo de finalResult
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _escuchando = false;
  bool _speechDisponible = false;

  // ── Whisper ──────────────────────────────────────────────────────────────
  final WhisperService _whisper = WhisperService();
  bool _whisperGrabando = false;
  bool _whisperTranscribiendo = false;
  bool _whisperSilencio = false; // true brevemente cuando VAD detecta silencio

  // ── Streaming de tokens ───────────────────────────────────────────────────
  String _streamingTokens = '';

  // ── Timing de inferencia LLM ──────────────────────────────────────────────
  DateTime? _tiempoInicioLlm;

  // Prompts de ejemplo del proyecto
  static const _ejemplos = [
    // ── Preguntas múltiples (multi-intent) ──
    'Registrar cliente Maria Lopez y registrar venta de arroz 10 unidades a 15 bolivianos',
    'Compra de azucar proveedor ABC 50 kg a 18 bolivianos y actualizar stock de arroz a 200',
    'Listar clientes y listar productos',
    // ── Preguntas simples ──
    'Registrar cliente nombre Maria apellido Lopez',
    'Crear producto azucar precio Bs 20',
    'Listar todos los productos',
    'Actualizar precio del arroz a Bs 15',
    'Actualizar stock de azucar cantidad 100',
    'Registrar compra de azucar cantidad 50 precio Bs 18 moneda Bs',
    'Registrar venta de arroz cantidad 10 precio Bs 16 moneda Bs',
    'Listar todas las ventas',
    'Consultar stock del arroz',
  ];

  @override
  void initState() {
    super.initState();
    // ━ ReAct via LLM on-device: Qwen2.5-3B corre directamente en el teléfono (sin servidor)
    _service.modoActivo = IaMode.onDevice;

    // Callback: si llama_cpp_dart falla (ej: libmtmd.so), la UI muestra el fallback
    _service.onFallbackToParser = (mensaje) {
      if (mounted) {
        setState(() {
          _fallbackActivo = true;
        });
      }
    };

    _checkHealth();
    _inicializarVoz();
    _inicializarWhisper();
    _verificarModelo();
    _cargarHistorial();

    // Streaming: cada token del LLM on-device actualiza la burbuja en vivo.
    _service.onToken = (token) {
      if (mounted && _cargando) {
        setState(() => _streamingTokens += token);
      }
    };
  }

  static const _kHistorialKey = 'ia_chat_history';
  static const _kMaxMensajes  = 60;

  Future<void> _cargarHistorial() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw   = prefs.getString(_kHistorialKey);
      if (raw == null || raw.isEmpty) return;
      final lista = (jsonDecode(raw) as List)
          .map((e) => IaMessage.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      if (mounted && lista.isNotEmpty) {
        setState(() => _messages.addAll(lista));
        _scrollToBottom();
      }
    } catch (_) {}
  }

  Future<void> _guardarHistorial() async {
    try {
      final prefs    = await SharedPreferences.getInstance();
      final visibles = _messages.where((m) => !m.isLoading).toList();
      final ultimos  = visibles.length > _kMaxMensajes
          ? visibles.sublist(visibles.length - _kMaxMensajes)
          : visibles;
      await prefs.setString(_kHistorialKey, jsonEncode(ultimos.map((m) => m.toJson()).toList()));
    } catch (_) {}
  }

  /// Verifica si el modelo GGUF ya está disponible en alguna ubicación conocida.
  /// Primero sin pedir permisos (copia previa o prefs). Si falla, intenta
  /// con permisos de almacenamiento externo (auto-detección en Downloads).
  Future<void> _verificarModelo() async {
    // Intento rápido sin permisos
    final disponible = await OnDeviceLlmService.modeloDisponible();
    if (disponible) {
      if (mounted) setState(() { _modeloListo = true; _modeloCargando = true; _progresoCopia = 0.0; });
      // Conectar progreso ANTES del warmUp (copia a dir privado si está en Downloads)
      _service.configurarProgresoCopia(
        (p) { if (mounted) setState(() => _progresoCopia = p); },
      );
      await _service.warmUp();
      if (mounted) setState(() { _modeloCargando = false; _progresoCopia = 0.0; });
      return;
    }

    // Auto-detección con permisos (busca en /storage/emulated/0/Download/)
    if (mounted) setState(() => _detectando = true);
    final detectado = await OnDeviceLlmService.autoDetectarConPermisos();
    if (mounted) {
      setState(() {
        _detectando = false;
        _modeloListo = detectado;
      });
    }
    if (detectado) {
      if (mounted) setState(() { _modeloCargando = true; _progresoCopia = 0.0; });
      _service.configurarProgresoCopia(
        (p) { if (mounted) setState(() => _progresoCopia = p); },
      );
      await _service.warmUp();
      if (mounted) setState(() { _modeloCargando = false; _progresoCopia = 0.0; });
    }
  }

  /// Detecta automáticamente o abre el file picker para seleccionar el .gguf.
  Future<void> _cargarModelo() async {
    setState(() { _modeloCargando = true; _progresoCopia = 0.0; });

    // 1. Intentar auto-detección con permisos primero
    final detectado = await OnDeviceLlmService.autoDetectarConPermisos();
    if (detectado) {
      if (mounted) {
        setState(() { _modeloCargando = false; _modeloListo = true; });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('✅ Modelo detectado en Descargas',
                style: GoogleFonts.inter(color: Colors.white)),
            backgroundColor: const Color(0xFF1A3A2A),
            behavior: SnackBarBehavior.floating,
          ),
        );
        _service.warmUp();
      }
      return;
    }

    // 2. Si no se detectó, abrir file picker con progreso de copia
    _service.configurarProgresoCopia(
      (p) { if (mounted) setState(() => _progresoCopia = p); },
    );

    final ok = await _service.seleccionarModelo();

    if (mounted) {
      setState(() {
        _modeloCargando = false;
        _modeloListo = ok;
        _progresoCopia = 0.0;
      });
      if (ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('✅ Modelo cargado correctamente',
                style: GoogleFonts.inter(color: Colors.white)),
            backgroundColor: const Color(0xFF1A3A2A),
            behavior: SnackBarBehavior.floating,
          ),
        );
        _service.warmUp();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('❌ No se encontró ni seleccionó el modelo',
                style: GoogleFonts.inter(color: Colors.white)),
            backgroundColor: const Color(0xFF3A1A1A),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }
  // Configura los parámetros del modelo antes de inicializar llama.cpp. Convierte la lista de tensor_split a un puntero en memoria nativa.
  Future<void> _inicializarVoz() async {
    final disponible = await _speech.initialize(
      onError: (e) => setState(() => _escuchando = false),
      onStatus: (s) {
        if (s == 'done' || s == 'notListening') {
          setState(() => _escuchando = false);
        }
      },
    );
    setState(() => _speechDisponible = disponible);
  }

  /// Inicializa Whisper (solicita permiso de micrófono para grabación).
  Future<void> _inicializarWhisper() async {
    _whisper.onEstadoGrabacion = (grabando) {
      if (mounted) setState(() => _whisperGrabando = grabando);
    };
    _whisper.onVolumen = (_) {};
    // VAD: cuando se detecta silencio prolongado, el servicio ya detuvo la
    // grabación — aquí transcribimos automáticamente igual que si el usuario
    // hubiera presionado "detener".
    _whisper.onSilencioDetectado = () {
      if (mounted) {
        setState(() => _whisperSilencio = true);
        Future.delayed(const Duration(milliseconds: 600), () {
          if (mounted) setState(() => _whisperSilencio = false);
        });
        _transcribirUltimaGrabacion();
      }
    };
    await WhisperService.solicitarPermisos();
  }

  /// Transcribe el archivo grabado más reciente y lo envía al chat.
  Future<void> _transcribirUltimaGrabacion() async {
    final rutaArchivo = _whisper.archivoTemporal;
    if (rutaArchivo == null) return;

    setState(() => _whisperTranscribiendo = true);
    try {
      final texto = await _whisper.transcribir(rutaArchivo);
      if (!mounted) return;
      setState(() => _whisperTranscribiendo = false);
      if (texto != null && texto.isNotEmpty) {
        _enviar(texto, true);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _whisperTranscribiendo = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('❌ Whisper: No se pudo transcribir.',
            style: GoogleFonts.inter(color: Colors.white, fontSize: 12)),
        backgroundColor: const Color(0xFF3A1A1A),
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  Future<void> _escucharVoz() async {
    if (!_speechDisponible) return;

    if (_escuchando) {
      // Detener grabación
      await _speech.stop();
      setState(() => _escuchando = false);
      return;
    }

    setState(() {
      _escuchando = true;
      _ctrl.clear();
    });
    _vozEnviada = false;

    await _speech.listen(
      onResult: (result) {
        if (result.finalResult && result.recognizedWords.trim().isNotEmpty && !_vozEnviada) {
          _vozEnviada = true;
          _speech.stop();
          _enviar(result.recognizedWords, true);
        }
      },
      listenOptions: stt.SpeechListenOptions(
        localeId: 'es_BO',           // Español Bolivia — fallback: 'es_ES'
        pauseFor: const Duration(seconds: 3),
        listenFor: const Duration(seconds: 30),
      ),
    );
  }

  /// Flujo Whisper:
  ///   - Si grabando → detener manualmente → transcribir.
  ///   - Si no grabando → iniciar (el VAD detiene automáticamente al silencio).
  Future<void> _escucharWhisper() async {
    if (_whisperGrabando) {
      await _whisper.detenerGrabacion();
      await _transcribirUltimaGrabacion();
      return;
    }

    _ctrl.clear();
    final iniciado = await _whisper.iniciarGrabacion();
    if (!iniciado && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('🎙 Whisper: No se pudo acceder al micrófono.',
            style: GoogleFonts.inter(color: Colors.white, fontSize: 12)),
        backgroundColor: const Color(0xFF3A1A1A),
        behavior: SnackBarBehavior.floating,
      ));
    }
  }


  @override
  void dispose() {
    _service.onToken = null;
    _ctrl.dispose();
    _scrollCtrl.dispose();
    _speech.stop();
    _whisper.dispose();
    super.dispose();
  }
  // Verifica conexión con el servicio activo (Ollama, on-device o parser local)
  Future<void> _checkHealth() async {
    final ok = await _service.checkHealth();
    setState(() { _iaOnline = ok; _checkingHealth = false; });
  }

  // ━ Flujo principal: ReAct loop ───────────────────────────────────────────────

  /// Envía el prompt al bucle ReAct:
  /// LLM lee specs OpenAPI → decide herramienta → ejecuta HTTP real →
  /// inyecta resultado en contexto → LLM decide siguiente acción → repite.
  Future<void> _enviar([String? textoFijo, bool porVoz = false]) async {
    final texto = (textoFijo ?? _ctrl.text).trim();
    if (texto.isEmpty || _cargando) return;

    _ctrl.clear();
    _tiempoInicioLlm = DateTime.now();
    setState(() {
      _streamingTokens = '';
      _messages.add(IaMessage.user(texto, isVoice: porVoz));
      _cargando = true;
      _messages.add(IaMessage.loading());
    });
    _scrollToBottom();

    try {
      final resultados = await _service.ejecutarReAct(
        texto,
        executor: _executor,
        onStep: (stepMsg, esDecisionLlm, actionData) {
          if (!mounted) return;
          setState(() {
            _messages.removeWhere((m) => m.isLoading);
            if (esDecisionLlm) {
              final elapsed = _tiempoInicioLlm != null
                  ? DateTime.now().difference(_tiempoInicioLlm!).inMilliseconds
                  : null;
              _tiempoInicioLlm = DateTime.now(); // reset para siguiente llamada LLM
              _streamingTokens = '';
              _messages.add(IaMessage.pensando(stepMsg, actionJson: actionData, elapsedMs: elapsed));
            }
            _messages.add(IaMessage.loading());
          });
          _scrollToBottom();
        },
      );

      // Quitar loader final y mostrar todos los resultados
      setState(() {
        _streamingTokens = '';
        _messages.removeWhere((m) => m.isLoading);
        _cargando = false;
        for (final r in resultados) {
          _messages.add(
            r.exito
                ? IaMessage.resultado(r.mensaje, sourceAction: r.sourceAction)
                : IaMessage.error(r.mensaje),
          );
        }
        // Si no hubo resultados, fue algo no-ERP
        if (resultados.isEmpty) {
          _messages.add(IaMessage.error(
            'No reconocí una instrucción ERP. Prueba: "registrar cliente Juan Lopez", '
            '"listar productos", "compra de arroz 10 unidades a 15 bolivianos".',
          ));
        }
      });
    } catch (e) {
      final esTimeout = e.toString().contains('TimeoutException') ||
          e.toString().contains('Future not completed');
      setState(() {
        _streamingTokens = '';
        _messages.removeWhere((m) => m.isLoading);
        _cargando = false;
        _messages.add(IaMessage.error(
          esTimeout
              ? '⏱️ El modelo tardó demasiado. Verifica que Ollama esté activo en la PC (WiFi).'
              : 'Error ReAct: $e',
        ));
      });
    }
    _scrollToBottom();
    _guardarHistorial();
  }



  void _scrollToBottom() {
    Future.delayed(const Duration(milliseconds: 150), () {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _limpiar() {
    setState(() => _messages.clear());
    SharedPreferences.getInstance()
        .then((p) => p.remove(_kHistorialKey));
  }

  @override
  Widget build(BuildContext context) {
    final teclado = MediaQuery.of(context).viewInsets.bottom > 0;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        title: Row(mainAxisSize: MainAxisSize.min, children: [
          const Text('🤖 '),
          Flexible(
            child: Text('Asistente IA',
                style: GoogleFonts.inter(fontWeight: FontWeight.w700),
                overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 8),
          _checkingHealth
              ? const SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 2))
              : Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: _iaOnline ? const Color(0xFF1A3A2A) : const Color(0xFF3A1A1A),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                        color: (_iaOnline ? const Color(0xFF2ECC71) : const Color(0xFFE74C3C)).withValues(alpha: 0.4)),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Container(
                        width: 5, height: 5,
                        decoration: BoxDecoration(
                            color: _iaOnline ? const Color(0xFF2ECC71) : const Color(0xFFE74C3C),
                            shape: BoxShape.circle)),
                    const SizedBox(width: 4),
                    Text(_iaOnline ? 'Online' : 'Offline',
                        style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: _iaOnline ? const Color(0xFF2ECC71) : const Color(0xFFE74C3C))),
                  ]),
                ),
        ]),
        leading: const BackButton(),
        actions: [
          // Selector de modo: onDevice ↔ Ollama ↔ Parser
          GestureDetector(
            onTap: () {
              setState(() {
                if (_service.modoActivo == IaMode.onDevice) {
                  _service.modoActivo = IaMode.ollama;
                } else if (_service.modoActivo == IaMode.ollama) {
                  _service.modoActivo = IaMode.local;
                } else {
                  _service.modoActivo = IaMode.onDevice;
                }
              });
              _checkHealth();
            },
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: _service.modoActivo == IaMode.onDevice
                    ? const Color(0xFF1A3A2A)
                    : _service.modoActivo == IaMode.local
                        ? const Color(0xFF1A2A3A)
                        : const Color(0xFF1A1A3A),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _service.modoActivo == IaMode.onDevice
                      ? const Color(0xFF2ECC71).withValues(alpha: 0.5)
                      : _service.modoActivo == IaMode.local
                          ? const Color(0xFF3498DB).withValues(alpha: 0.5)
                          : const Color(0xFF6C63FF).withValues(alpha: 0.5),
                ),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(
                  _service.modoActivo == IaMode.onDevice
                      ? Icons.phone_android_rounded
                      : _service.modoActivo == IaMode.local
                          ? Icons.code_rounded
                          : Icons.cloud_rounded,
                  size: 12,
                  color: _service.modoActivo == IaMode.onDevice
                      ? const Color(0xFF2ECC71)
                      : _service.modoActivo == IaMode.local
                          ? const Color(0xFF3498DB)
                          : const Color(0xFF6C63FF),
                ),
                const SizedBox(width: 4),
                Text(
                  _service.modoActivo == IaMode.onDevice
                      ? (_fallbackActivo ? 'Parser ⚡' : 'On-Device')
                      : _service.modoActivo == IaMode.local
                          ? 'Parser'
                          : 'Ollama',
                  style: GoogleFonts.inter(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: _service.modoActivo == IaMode.onDevice
                        ? (_fallbackActivo ? const Color(0xFFFFB347) : const Color(0xFF2ECC71))
                        : _service.modoActivo == IaMode.local
                            ? const Color(0xFF3498DB)
                            : const Color(0xFF6C63FF),
                  ),
                ),
              ]),
            ),
          ),
          if (_messages.isNotEmpty)
            IconButton(icon: const Icon(Icons.delete_sweep_rounded), onPressed: _limpiar, tooltip: 'Limpiar chat'),
          IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _checkHealth, tooltip: 'Verificar conexión'),
        ],
      ),
      body: Column(
        children: [
          // Banner offline (solo modo Ollama)
          if (_service.modoActivo == IaMode.ollama && !_iaOnline && !_checkingHealth)
            _buildOfflineBanner(),
          // Banner fallback: on-device falló → usando Parser local
          if (_fallbackActivo && _service.modoActivo == IaMode.onDevice)
            _buildFallbackBanner(),
          // Banner de carga del modelo GGUF (solo modo on-device, si no hay fallback)
          if (_service.modoActivo == IaMode.onDevice && !_modeloListo && !_fallbackActivo)
            _buildModeloBanner(),
          // Barra de progreso de copia
          if (_modeloCargando)
            _buildProgresoBar(),
          Expanded(
            child: _messages.isEmpty ? _buildWelcome() : _buildChat(),
          ),
          if (!teclado) _buildEjemplos(),
          _buildInput(),
        ],
      ),
    );
  }

  /// Banner que aparece cuando el modelo GGUF no está cargado aún.
  Widget _buildModeloBanner() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A2E),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF6C63FF).withValues(alpha: 0.5)),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          const Icon(Icons.memory_rounded, color: Color(0xFF6C63FF), size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _detectando ? 'Buscando modelo...' : 'Modelo Qwen2.5 no cargado',
              style: GoogleFonts.inter(
                fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white),
            ),
          ),
        ]),
        const SizedBox(height: 4),
        Text(
          _detectando
              ? 'Buscando en /storage/emulated/0/Download/...'
              : 'El archivo Qwen2.5-3B-Instruct-Q4_K_M.gguf no fue encontrado.\n'
                'Toca "Detectar" si está en tu carpeta Descargas.',
          style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF8A8AA0)),
        ),
        const SizedBox(height: 10),
        if (_detectando)
          const LinearProgressIndicator(
            backgroundColor: Color(0xFF2A2A3E),
            valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF6C63FF)),
          )
        else
          Row(children: [
            // Botón principal: detectar automáticamente
            Expanded(
              flex: 2,
              child: ElevatedButton.icon(
                onPressed: _modeloCargando ? null : _cargarModelo,
                icon: _modeloCargando
                    ? const SizedBox(width: 14, height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.search_rounded, size: 16),
                label: Text(
                  _modeloCargando ? 'Buscando...' : 'Detectar modelo',
                  style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF6C63FF),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
              ),
            ),
            const SizedBox(width: 8),
            // Botón secundario: seleccionar manualmente
            Expanded(
              flex: 1,
              child: OutlinedButton.icon(
                onPressed: _modeloCargando ? null : () async {
                  setState(() { _modeloCargando = true; _progresoCopia = 0.0; });
                  _service.configurarProgresoCopia(
                    (p) { if (mounted) setState(() => _progresoCopia = p); },
                  );
                  final ok = await _service.seleccionarModelo();
                  if (mounted) {
                    setState(() { _modeloCargando = false; _modeloListo = ok; _progresoCopia = 0.0; });
                    if (ok) _service.warmUp();
                  }
                },
                icon: const Icon(Icons.folder_open_rounded, size: 14),
                label: Text('Buscar',
                    style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF8A8AA0),
                  side: BorderSide(color: const Color(0xFF6C63FF).withValues(alpha: 0.4)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
              ),
            ),
          ]),
      ]),
    ).animate().fadeIn(duration: 300.ms);
  }

  /// Barra de progreso de copia del modelo.
  Widget _buildProgresoBar() {
    final pct = (_progresoCopia * 100).toInt();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: const Color(0xFF12121E),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Copiando modelo al dispositivo...',
                style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF8A8AA0))),
            Text('$pct%',
                style: GoogleFonts.inter(
                    fontSize: 11, fontWeight: FontWeight.w700,
                    color: const Color(0xFF6C63FF))),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: _progresoCopia,
            minHeight: 6,
            backgroundColor: const Color(0xFF2A2A3E),
            valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF6C63FF)),
          ),
        ),
      ]),
    );
  }

  Widget _buildOfflineBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: const Color(0xFF3A1A1A),
      child: Row(children: [
        const Icon(Icons.warning_rounded, color: Color(0xFFE74C3C), size: 16),
        const SizedBox(width: 8),
        Expanded(child: Text(
          _service.modoActivo == IaMode.local
              ? 'Modelo corriendo localmente en el dispositivo. Sin conexión requerida.'
              : 'Servidor Ollama (EC2) no disponible. Verifica que esté activo.',
          style: GoogleFonts.inter(fontSize: 12, color: const Color(0xFFE74C3C)),
        )),
      ]),
    );
  }

  /// Banner que aparece cuando llama_cpp_dart falla (ej: libmtmd.so no encontrada)
  /// y el sistema cae automáticamente al Parser local como respaldo.
  Widget _buildFallbackBanner() {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1A0A),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFFB347).withValues(alpha: 0.3)),
      ),
      child: Row(children: [
        const Icon(Icons.bolt_rounded, color: Color(0xFFFFB347), size: 15),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'NLP Parser activo · sin servidor · comandos ERP disponibles',
            style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFFBB8833)),
          ),
        ),
        GestureDetector(
          onTap: () => setState(() => _fallbackActivo = false),
          child: const Icon(Icons.close_rounded, color: Color(0xFF6A5A2A), size: 16),
        ),
      ]),
    ).animate().fadeIn(duration: 200.ms);
  }

  Widget _buildWelcome() {
    const modulos = [
      (emoji: '🧑', nombre: 'Cliente',     color: Color(0xFF6C63FF), acciones: 'crear · listar · eliminar'),
      (emoji: '📦', nombre: 'Producto',    color: Color(0xFF3498DB), acciones: 'crear · listar · precio'),
      (emoji: '🏭', nombre: 'Inventario',  color: Color(0xFFE67E22), acciones: 'stock · consultar'),
      (emoji: '🛒', nombre: 'Compra',      color: Color(0xFF2ECC71), acciones: 'registrar · listar'),
      (emoji: '💰', nombre: 'Venta',       color: Color(0xFFE74C3C), acciones: 'registrar · listar'),
    ];

    return SingleChildScrollView(
      physics: const ClampingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const SizedBox(height: 12),
        // Robot con glow
        Container(
          width: 80, height: 80,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [BoxShadow(color: const Color(0xFF6C63FF).withValues(alpha: 0.3), blurRadius: 24, spreadRadius: 4)],
          ),
          child: const Text('🤖', style: TextStyle(fontSize: 56), textAlign: TextAlign.center),
        ),
        const SizedBox(height: 14),
        Text('Asistente ERP',
            style: GoogleFonts.inter(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white),
            textAlign: TextAlign.center),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xFF6C63FF).withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFF6C63FF).withValues(alpha: 0.3)),
          ),
          child: Text('NLP Local · Sin servidor · Tiempo real',
              style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: const Color(0xFF9B91FF))),
        ),
        const SizedBox(height: 20),
        Align(
          alignment: Alignment.centerLeft,
          child: Text('Módulos disponibles',
              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: const Color(0xFF8A8AA0))),
        ),
        const SizedBox(height: 10),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 2.4,
          children: modulos.map((m) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: m.color.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: m.color.withValues(alpha: 0.25)),
            ),
            child: Row(children: [
              Text(m.emoji, style: const TextStyle(fontSize: 18)),
              const SizedBox(width: 8),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(m.nombre, style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
                Text(m.acciones, style: GoogleFonts.inter(fontSize: 9, color: m.color.withValues(alpha: 0.8)), overflow: TextOverflow.ellipsis),
              ])),
            ]),
          )).toList(),
        ),
        const SizedBox(height: 8),
      ]),
    ).animate().fadeIn(duration: 400.ms).slideY(begin: 0.05, end: 0, duration: 400.ms);
  }

  Widget _buildChat() {
    return ListView.builder(
      controller: _scrollCtrl,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      itemCount: _messages.length,
      itemBuilder: (ctx, i) {
        final msg = _messages[i];
        final isLastLoading =
            msg.isLoading && i == _messages.length - 1 && _cargando;
        return _MessageBubble(
          message: msg,
          streamingText: isLastLoading ? _streamingTokens : null,
        )
            .animate()
            .fadeIn(duration: 200.ms)
            .slideY(begin: 0.2, end: 0, duration: 200.ms);
      },
    );
  }

  Widget _buildEjemplos() {
    return SizedBox(
      height: 42,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        itemCount: _ejemplos.length,
        itemBuilder: (ctx, i) => GestureDetector(
          onTap: () => _enviar(_ejemplos[i]),
          child: Container(
            margin: const EdgeInsets.only(right: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFF2A2A3E),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFF6C63FF).withValues(alpha: 0.3)),
            ),
            child: Text(
              _ejemplos[i],
              style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF8A8AA0)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInput() {
    final grabandoVoz = _escuchando || _whisperGrabando || _whisperTranscribiendo || _whisperSilencio;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
      padding: EdgeInsets.fromLTRB(
        16, 8, 16,
        MediaQuery.of(context).viewInsets.bottom +
            MediaQuery.of(context).padding.bottom +
            16,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E2E),
        border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
      ),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        child: grabandoVoz
            ? _buildGrabandoIndicador()
            : _buildInputNormal(),
      ),
    );
  }

  /// Indicador centrado que reemplaza el campo de texto mientras se graba.
  Widget _buildGrabandoIndicador() {
    final esTranscribiendo = _whisperTranscribiendo || _whisperSilencio;
    final color = _escuchando
        ? const Color(0xFFE74C3C)
        : esTranscribiendo
            ? const Color(0xFFFFB347)
            : const Color(0xFFFF6B35);
    final etiqueta = _whisperSilencio
        ? 'Procesando...'
        : _whisperTranscribiendo
            ? 'Transcribiendo...'
            : _escuchando
                ? 'Escuchando...'
                : 'Grabando — suelta al terminar';

    return SizedBox(
      key: const ValueKey('grabando'),
      height: 44,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // Ícono animado / spinner
          esTranscribiendo
              ? SizedBox(
                  width: 22, height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: color,
                  ),
                )
              : Icon(
                  _escuchando ? Icons.mic_rounded : Icons.graphic_eq_rounded,
                  color: color,
                  size: 22,
                ).animate(onPlay: (c) => c.repeat())
                  .scaleXY(begin: 1.0, end: 1.2, duration: 600.ms, curve: Curves.easeInOut)
                  .then()
                  .scaleXY(begin: 1.2, end: 1.0, duration: 600.ms, curve: Curves.easeInOut),
          const SizedBox(width: 12),
          // Texto de estado
          Text(
            etiqueta,
            style: GoogleFonts.inter(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
          const SizedBox(width: 20),
          // Botón detener — solo visible mientras graba (no durante transcripción)
          if (!esTranscribiendo)
            GestureDetector(
              onTap: _escuchando
                  ? _escucharVoz
                  : () async {
                      await _whisper.detenerGrabacion();
                      await _transcribirUltimaGrabacion();
                    },
              child: Container(
                width: 36, height: 36,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: color.withValues(alpha: 0.4)),
                ),
                child: Icon(Icons.stop_rounded, color: color, size: 18),
              ),
            ),
        ],
      ),
    ).animate().fadeIn(duration: 200.ms);
  }

  /// Campo de texto + botón enviar normales (estado sin grabación activa).
  Widget _buildInputNormal() {
    return SizedBox(
      key: const ValueKey('normal'),
      child: Row(children: [
        // ── Botón Micrófono ───────────────────────────────────────────────────
        GestureDetector(
          onTap: _speechDisponible ? _escucharVoz : _escucharWhisper,
          child: Container(
            width: 44, height: 44,
            margin: const EdgeInsets.only(right: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF2A2A3E),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
            ),
            child: const Icon(Icons.mic_none_rounded,
                color: Color(0xFF8A8AA0), size: 20),
          ),
        ),
        // ── Campo de texto ────────────────────────────────────────────────────
        Expanded(
          child: TextField(
            controller: _ctrl,
            style: GoogleFonts.inter(color: Colors.white, fontSize: 14),
            maxLines: null,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _enviar(),
            decoration: InputDecoration(
              hintText: 'Escribe en lenguaje natural...',
              hintStyle: GoogleFonts.inter(
                fontSize: 13,
                color: const Color(0xFF8A8AA0),
              ),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
          ),
        ),
        const SizedBox(width: 10),
        // ── Botón Enviar ──────────────────────────────────────────────────────
        GestureDetector(
          onTap: _cargando ? null : _enviar,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 44, height: 44,
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: _cargando
                  ? [const Color(0xFF4A4A6A), const Color(0xFF4A4A6A)]
                  : [const Color(0xFF6C63FF), const Color(0xFF9B3FBF)]),
              borderRadius: BorderRadius.circular(12),
            ),
            child: _cargando
                ? const Center(child: SizedBox(width: 18, height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)))
                : const Icon(Icons.send_rounded, color: Colors.white, size: 20),
          ),
        ),
      ]),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  final IaMessage message;
  final String? streamingText;
  const _MessageBubble({required this.message, this.streamingText});

  @override
  Widget build(BuildContext context) {
    if (message.isLoading) {
      final tokens = streamingText ?? '';
      final hayTokens = tokens.trim().isNotEmpty;
      return Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(bottom: 12),
          constraints: const BoxConstraints(maxWidth: 320),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF1E1E2E),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF6C63FF).withValues(alpha: 0.25)),
          ),
          child: hayTokens
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      const SizedBox(width: 12, height: 12,
                          child: CircularProgressIndicator(strokeWidth: 1.5, color: Color(0xFF6C63FF))),
                      const SizedBox(width: 8),
                      Text('Generando...',
                          style: GoogleFonts.inter(fontSize: 10,
                              color: const Color(0xFF6C63FF), fontWeight: FontWeight.w600)),
                    ]),
                    const SizedBox(height: 8),
                    Text(
                      tokens,
                      style: GoogleFonts.jetBrainsMono(
                          fontSize: 11, color: const Color(0xFF8A8AA0), height: 1.5),
                    ),
                  ],
                )
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  const SizedBox(width: 16, height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF6C63FF))),
                  const SizedBox(width: 12),
                  Text('Procesando...',
                      style: GoogleFonts.inter(fontSize: 13, color: const Color(0xFF8A8AA0))),
                ]),
        ),
      );
    }

    final isUser = message.role == MessageRole.user;
    final isError = message.role == MessageRole.error;

    if (isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            // Badge voz/texto + hora
            Padding(
              padding: const EdgeInsets.only(right: 4, bottom: 4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(
                  message.isVoice ? Icons.mic_rounded : Icons.keyboard_rounded,
                  size: 10,
                  color: const Color(0xFF8A8AA0),
                ),
                const SizedBox(width: 3),
                Text(
                  message.isVoice ? 'Audio' : 'Texto',
                  style: GoogleFonts.inter(fontSize: 9, color: const Color(0xFF8A8AA0)),
                ),
                const SizedBox(width: 8),
                Text(
                  DateFormat('HH:mm').format(message.timestamp),
                  style: GoogleFonts.inter(fontSize: 9, color: const Color(0xFF6A6A80)),
                ),
              ]),
            ),
            Container(
              margin: const EdgeInsets.only(bottom: 12, left: 60),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: message.isVoice
                      ? [const Color(0xFFE74C3C), const Color(0xFF9B3FBF)]
                      : [const Color(0xFF6C63FF), const Color(0xFF9B3FBF)],
                ),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(16),
                  topRight: Radius.circular(16),
                  bottomLeft: Radius.circular(16),
                  bottomRight: Radius.circular(4),
                ),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (message.isVoice) ...[
                  const Icon(Icons.mic_rounded, size: 13, color: Colors.white70),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(message.text,
                      style: GoogleFonts.inter(fontSize: 14, color: Colors.white)),
                ),
              ]),
            ),
          ],
        ),
      );
    }

    if (isError) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(bottom: 12, right: 60),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF3A1A1A),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE74C3C).withValues(alpha: 0.4)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.error_outline_rounded, color: Color(0xFFE74C3C), size: 16),
            const SizedBox(width: 8),
            Flexible(child: Text(message.text, style: GoogleFonts.inter(fontSize: 13, color: const Color(0xFFE74C3C)))),
          ]),
        ),
      );
    }

    // ── Burbuja estructurada PENSANDO: Razonamiento + JSON del modelo ──────────
    if (message.role == MessageRole.pensando) {
      return _buildPensandoBubble(message);
    }

    // ── Burbuja estructurada RESULTADO: Ejecución ERP ───────────────────────────
    if (message.role == MessageRole.resultado) {
      return _buildResultadoBubble(message);
    }

    // Respuesta del modelo IA
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12, right: 30),
        decoration: BoxDecoration(
          color: const Color(0xFF1E1E2E),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(4),
            topRight: Radius.circular(16),
            bottomLeft: Radius.circular(16),
            bottomRight: Radius.circular(16),
          ),
          border: Border.all(color: const Color(0xFF6C63FF).withValues(alpha: 0.3)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (message.hasStructuredData) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF6C63FF).withValues(alpha: 0.1),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(4),
                  topRight: Radius.circular(16),
                ),
              ),
              child: Row(children: [
                Icon(
                  message.hasMultipleActions
                      ? Icons.auto_awesome_mosaic_rounded
                      : Icons.auto_awesome_rounded,
                  color: const Color(0xFF6C63FF),
                  size: 14,
                ),
                const SizedBox(width: 6),
                Text(
                  message.actionLabel,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF6C63FF),
                  ),
                ),
                const Spacer(),
                GestureDetector(
                  onTap: () => Clipboard.setData(ClipboardData(text: message.text)),
                  child: const Icon(Icons.copy_rounded, color: Color(0xFF8A8AA0), size: 14),
                ),
              ]),
            ),
          ],
          Padding(
            padding: const EdgeInsets.all(14),
            child: message.parsedJsonList != null
                ? _buildJsonListView(message.parsedJsonList!)
                : message.parsedJson != null
                    ? _buildJsonView(message.parsedJson!)
                    : Text(
                        message.text,
                        style: GoogleFonts.inter(fontSize: 13, color: Colors.white),
                      ),
          ),
        ]),
      ),
    );
  }

  String _formatElapsed(int ms) {
    if (ms < 1000) return '${ms}ms';
    return '${(ms / 1000).toStringAsFixed(1)}s';
  }

  // ── Bubble: Razonamiento + JSON del modelo ────────────────────────────────────
  Widget _buildPensandoBubble(IaMessage message) {
    final actionJson = message.actionJson;
    final tool    = actionJson?['tool']?.toString() ?? '';
    final act     = actionJson?['action']?.toString() ?? '';
    final payload = actionJson?['payload'] as Map<String, dynamic>? ?? {};
    final isParser = message.text.contains('Parser');
    final sourceLabel = isParser ? 'Parser NLP' : 'LLM On-Device';
    final sourceColor = isParser ? const Color(0xFF3498DB) : const Color(0xFF6C63FF);

    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8, right: 40),
        decoration: BoxDecoration(
          color: const Color(0xFF1E1A08),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFF39C12).withValues(alpha: 0.35)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // ── Header: Razonamiento ─────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF39C12).withValues(alpha: 0.1),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(16), topRight: Radius.circular(16)),
            ),
            child: Row(children: [
              const Icon(Icons.psychology_rounded, color: Color(0xFFF39C12), size: 14),
              const SizedBox(width: 6),
              Text('Razonamiento del modelo',
                  style: GoogleFonts.inter(
                      fontSize: 11, fontWeight: FontWeight.w700, color: const Color(0xFFF39C12))),
              const Spacer(),
              Text(
                DateFormat('HH:mm').format(message.timestamp),
                style: GoogleFonts.inter(fontSize: 9, color: const Color(0xFFF39C12).withValues(alpha: 0.5)),
              ),
              if (message.elapsedMs != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFB347).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFFFFB347).withValues(alpha: 0.3)),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Text('⚡', style: TextStyle(fontSize: 8)),
                    const SizedBox(width: 2),
                    Text(
                      _formatElapsed(message.elapsedMs!),
                      style: GoogleFonts.jetBrainsMono(
                          fontSize: 9, fontWeight: FontWeight.w700,
                          color: const Color(0xFFFFB347)),
                    ),
                  ]),
                ),
              ],
            ]),
          ),
          // ── Sección 1: fuente + tool · action ────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Row(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: sourceColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: sourceColor.withValues(alpha: 0.3)),
                ),
                child: Text(sourceLabel,
                    style: GoogleFonts.jetBrainsMono(
                        fontSize: 9, fontWeight: FontWeight.w700, color: sourceColor)),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.arrow_forward_rounded, size: 12, color: Color(0xFF8A8AA0)),
              const SizedBox(width: 8),
              Flexible(
                child: Text('$tool · $act',
                    style: GoogleFonts.inter(
                        fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
              ),
            ]),
          ),
          // ── Divider ──────────────────────────────────────────────────────────
          Divider(height: 1, color: const Color(0xFFF39C12).withValues(alpha: 0.12)),
          // ── Sección 2: JSON del modelo ────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.data_object_rounded, color: Color(0xFF6C63FF), size: 13),
                const SizedBox(width: 5),
                Text('JSON del modelo',
                    style: GoogleFonts.inter(
                        fontSize: 10, fontWeight: FontWeight.w700, color: const Color(0xFF6C63FF))),
              ]),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF13131F),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _jLine('{'),
                  _jKV('  "tool"',    '"$tool"',  const Color(0xFF3498DB)),
                  _jKV('  "action"',  '"$act"',   const Color(0xFF2ECC71)),
                  if (payload.isNotEmpty) ...[
                    _jLine('  "payload": {'),
                    ...payload.entries.map((e) =>
                        _jKV('    "${e.key}"', '"${e.value}"', const Color(0xFFE67E22))),
                    _jLine('  }'),
                  ] else
                    _jKV('  "payload"', '{}', const Color(0xFF8A8AA0)),
                  _jLine('}'),
                ]),
              ),
            ]),
          ),
        ]),
      ),
    ).animate().fadeIn(duration: 200.ms);
  }

  // ── Bubble: Ejecución ERP ─────────────────────────────────────────────────────
  Widget _buildResultadoBubble(IaMessage message) {
    final src    = message.sourceAction;
    final tool   = src?['tool']?.toString() ?? '';
    final act    = src?['action']?.toString() ?? '';
    final (method, endpoint) = _endpointInfo(tool, act);

    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12, right: 40),
        decoration: BoxDecoration(
          color: const Color(0xFF0F2A1A),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFF2ECC71).withValues(alpha: 0.35)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // ── Header: Ejecución ERP ─────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF2ECC71).withValues(alpha: 0.08),
              borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(16), topRight: Radius.circular(16)),
            ),
            child: Row(children: [
              const Icon(Icons.cloud_done_rounded, color: Color(0xFF2ECC71), size: 14),
              const SizedBox(width: 6),
              Text('Ejecución ERP',
                  style: GoogleFonts.inter(
                      fontSize: 11, fontWeight: FontWeight.w700, color: const Color(0xFF2ECC71))),
              const Spacer(),
              Text(
                DateFormat('HH:mm').format(message.timestamp),
                style: GoogleFonts.inter(fontSize: 9, color: const Color(0xFF2ECC71).withValues(alpha: 0.5)),
              ),
              const SizedBox(width: 8),
              // Badge 200 OK
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF2ECC71).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text('200 OK',
                    style: GoogleFonts.jetBrainsMono(
                        fontSize: 9, fontWeight: FontWeight.w700, color: const Color(0xFF2ECC71))),
              ),
            ]),
          ),
          // ── Endpoint HTTP ─────────────────────────────────────────────────────
          if (endpoint.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Row(children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF3498DB).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(method,
                      style: GoogleFonts.jetBrainsMono(
                          fontSize: 9, fontWeight: FontWeight.w700, color: const Color(0xFF3498DB))),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(endpoint,
                      style: GoogleFonts.jetBrainsMono(fontSize: 10, color: const Color(0xFF8A8AA0)),
                      overflow: TextOverflow.ellipsis),
                ),
              ]),
            ),
          // ── Divider ──────────────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Divider(height: 1, color: const Color(0xFF2ECC71).withValues(alpha: 0.12)),
          ),
          // ── Mensaje resultado ─────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(message.text,
                style: GoogleFonts.inter(
                    fontSize: 13, color: const Color(0xFF2ECC71), fontWeight: FontWeight.w500)),
          ),
        ]),
      ),
    ).animate().fadeIn(duration: 200.ms);
  }

  // ── Helpers JSON línea / key-value ────────────────────────────────────────────
  Widget _jLine(String text) => Text(
        text,
        style: GoogleFonts.jetBrainsMono(fontSize: 10, color: const Color(0xFF5A5A7A)),
      );

  Widget _jKV(String key, String value, Color valueColor) => RichText(
        text: TextSpan(children: [
          TextSpan(
              text: '$key: ',
              style: GoogleFonts.jetBrainsMono(fontSize: 10, color: const Color(0xFF5A5A7A))),
          TextSpan(
              text: value,
              style: GoogleFonts.jetBrainsMono(
                  fontSize: 10, color: valueColor, fontWeight: FontWeight.w600)),
          TextSpan(
              text: ',',
              style: GoogleFonts.jetBrainsMono(fontSize: 10, color: const Color(0xFF5A5A7A))),
        ]),
      );

  // ── Mapeo tool/action → HTTP method + endpoint ────────────────────────────────
  (String, String) _endpointInfo(String tool, String action) {
    const base = '/dev';
    return switch (tool) {
      'cliente' => switch (action) {
          'crear'    => ('POST',   '$base/clientes'),
          'listar'   => ('GET',    '$base/clientes'),
          'eliminar' => ('DELETE', '$base/clientes/{id}'),
          _ => ('', ''),
        },
      'producto' => switch (action) {
          'crear'             => ('POST',   '$base/productos'),
          'listar'            => ('GET',    '$base/productos'),
          'actualizar_precio' => ('PATCH',  '$base/productos/{id}'),
          'eliminar'          => ('DELETE', '$base/productos/{id}'),
          _ => ('', ''),
        },
      'inventario' => switch (action) {
          'actualizar_stock' => ('POST', '$base/inventario/movimiento'),
          'consultar_stock'  => ('GET',  '$base/inventario/{id}'),
          _ => ('', ''),
        },
      'compra' => switch (action) {
          'registrar' => ('POST', '$base/compras'),
          'listar'    => ('GET',  '$base/compras'),
          _ => ('', ''),
        },
      'venta' => switch (action) {
          'registrar' => ('POST', '$base/ventas'),
          'listar'    => ('GET',  '$base/ventas'),
          _ => ('', ''),
        },
      _ => ('', ''),
    };
  }

  /// Muestra múltiples tarjetas de acción numeradas (multi-intención).
  Widget _buildJsonListView(List<Map<String, dynamic>> list) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: list.asMap().entries.map((entry) {
        final idx = entry.key;
        final json = entry.value;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (list.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(children: [
                  Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: const Color(0xFF6C63FF),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Center(
                      child: Text(
                        '${idx + 1}',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Acción ${idx + 1}',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF8A8AA0),
                    ),
                  ),
                ]),
              ),
            _buildJsonView(json),
            if (idx < list.length - 1)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Divider(color: Colors.white.withValues(alpha: 0.07), height: 1),
              ),
          ],
        );
      }).toList(),
    );
  }

  Widget _buildJsonView(Map<String, dynamic> json) {
    final tool = json['tool'] ?? '';
    final action = json['action'] ?? '';
    final payload = json['payload'] as Map<String, dynamic>? ?? {};

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _jsonRow('tool', tool, const Color(0xFF3498DB)),
      const SizedBox(height: 4),
      _jsonRow('action', action, const Color(0xFF2ECC71)),
      if (payload.isNotEmpty) ...[
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFF13131F),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('payload:',
                style: GoogleFonts.jetBrainsMono(
                    fontSize: 11, color: const Color(0xFF8A8AA0))),
            const SizedBox(height: 4),
            ...payload.entries.map((e) => Padding(
                  padding: const EdgeInsets.only(left: 12, top: 2),
                  child: RichText(
                    text: TextSpan(children: [
                      TextSpan(
                          text: '  ${e.key}: ',
                          style: GoogleFonts.jetBrainsMono(
                              fontSize: 11, color: const Color(0xFF8A8AA0))),
                      TextSpan(
                          text: '"${e.value}"',
                          style: GoogleFonts.jetBrainsMono(
                              fontSize: 11, color: const Color(0xFFE67E22))),
                    ]),
                  ),
                )),
          ]),
        ),
      ],
    ]);
  }

  Widget _jsonRow(String key, dynamic value, Color valueColor) => RichText(
        text: TextSpan(children: [
          TextSpan(
              text: '$key: ',
              style: GoogleFonts.jetBrainsMono(
                  fontSize: 12, color: const Color(0xFF8A8AA0))),
          TextSpan(
              text: '"$value"',
              style: GoogleFonts.jetBrainsMono(
                  fontSize: 12,
                  color: valueColor,
                  fontWeight: FontWeight.w600)),
        ]),
      );
}

