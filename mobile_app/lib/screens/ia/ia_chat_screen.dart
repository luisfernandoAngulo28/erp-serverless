import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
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
  final _service = IaService();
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
  String _fallbackMensaje = '';       // mensaje de error para mostrar al usuario

  // ── Voz nativa (speech_to_text) ──────────────────────────────────────────
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _escuchando = false;
  bool _speechDisponible = false;

  // ── Whisper (HuggingFace) ────────────────────────────────────────────────
  final WhisperService _whisper = WhisperService();
  bool _whisperGrabando = false;
  bool _whisperTranscribiendo = false;
  double _whisperVolumen = 0.0;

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
    // ━ ReAct via LLM on-device: Gemma corre directamente en el teléfono (sin servidor)
    _service.modoActivo = IaMode.onDevice;

    // Callback: si llama_cpp_dart falla (ej: libmtmd.so), la UI muestra el fallback
    _service.onFallbackToParser = (mensaje) {
      if (mounted) {
        setState(() {
          _fallbackActivo = true;
          _fallbackMensaje = mensaje;
        });
      }
    };

    _checkHealth();
    _inicializarVoz();
    _inicializarWhisper();
    _verificarModelo();
  }

  /// Verifica si el modelo GGUF ya está disponible en alguna ubicación conocida.
  /// Primero sin pedir permisos (copia previa o prefs). Si falla, intenta
  /// con permisos de almacenamiento externo (auto-detección en Downloads).
  Future<void> _verificarModelo() async {
    // Intento rápido sin permisos
    final disponible = await OnDeviceLlmService.modeloDisponible();
    if (disponible) {
      if (mounted) setState(() => _modeloListo = true);
      _service.warmUp();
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
    if (detectado) _service.warmUp();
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

  Future<void> _inicializarVoz() async {
    final disponible = await _speech.initialize(
      onError: (e) => setState(() => _escuchando = false),
      onStatus: (s) {
        if (s == 'done' || s == 'notListening') {
          setState(() => _escuchando = false);
          // Si capturó texto, enviar automáticamente
          final texto = _ctrl.text.trim();
          if (texto.isNotEmpty) _enviar();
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
    _whisper.onVolumen = (vol) {
      if (mounted) setState(() => _whisperVolumen = vol);
    };
    await WhisperService.solicitarPermisos();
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
      _ctrl.clear(); // limpia campo para mostrar lo que se escucha
    });

    await _speech.listen(
      onResult: (result) {
        setState(() => _ctrl.text = result.recognizedWords);
        // Mover cursor al final
        _ctrl.selection = TextSelection.fromPosition(
          TextPosition(offset: _ctrl.text.length),
        );
      },
      listenOptions: stt.SpeechListenOptions(
        localeId: 'es_BO',           // Español Bolivia — fallback: 'es_ES'
        pauseFor: const Duration(seconds: 3),
        listenFor: const Duration(seconds: 30),
      ),
    );
  }

  /// Flujo Whisper (HuggingFace):
  ///   1. Si ya está grabando → detener → transcribir → mostrar resultado.
  ///   2. Si no está grabando → iniciar grabación (máx. 10 segundos).
  Future<void> _escucharWhisper() async {
    if (_whisperGrabando) {
      // Detener y transcribir
      final rutaArchivo = await _whisper.detenerGrabacion();
      if (rutaArchivo == null) return;

      setState(() => _whisperTranscribiendo = true);

      try {
        final texto = await _whisper.transcribir(rutaArchivo);
        if (mounted) {
          setState(() {
            _whisperTranscribiendo = false;
            if (texto != null && texto.isNotEmpty) {
              _ctrl.text = texto;
              _ctrl.selection = TextSelection.fromPosition(
                TextPosition(offset: texto.length),
              );
            }
          });
          // Auto-enviar si hay texto
          if (texto != null && texto.isNotEmpty) _enviar();
        }
      } catch (e) {
        if (mounted) {
          setState(() => _whisperTranscribiendo = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '❌ Whisper: No se pudo transcribir. Verifica tu token HF.',
                style: GoogleFonts.inter(color: Colors.white, fontSize: 12),
              ),
              backgroundColor: const Color(0xFF3A1A1A),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
      return;
    }

    // Iniciar grabación
    _ctrl.clear();
    final iniciado = await _whisper.iniciarGrabacion();
    if (!iniciado && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '🎙 Whisper: No se pudo acceder al micrófono.',
            style: GoogleFonts.inter(color: Colors.white, fontSize: 12),
          ),
          backgroundColor: const Color(0xFF3A1A1A),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // Auto-detener después de 10 segundos (longitud máxima sugerida)
    Future.delayed(const Duration(seconds: 10), () {
      if (_whisperGrabando && mounted) _escucharWhisper();
    });
  }


  @override
  void dispose() {
    _ctrl.dispose();
    _scrollCtrl.dispose();
    _speech.stop();
    _whisper.dispose();
    super.dispose();
  }

  Future<void> _checkHealth() async {
    final ok = await _service.checkHealth();
    setState(() { _iaOnline = ok; _checkingHealth = false; });
  }

  // ━ Flujo principal: ReAct loop ───────────────────────────────────────────────

  /// Envía el prompt al bucle ReAct:
  /// LLM lee specs OpenAPI → decide herramienta → ejecuta HTTP real →
  /// inyecta resultado en contexto → LLM decide siguiente acción → repite.
  Future<void> _enviar([String? textoFijo]) async {
    final texto = (textoFijo ?? _ctrl.text).trim();
    if (texto.isEmpty || _cargando) return;

    _ctrl.clear();
    setState(() {
      _messages.add(IaMessage.user(texto));
      _cargando = true;
      _messages.add(IaMessage.loading());
    });
    _scrollToBottom();

    try {
      final resultados = await _service.ejecutarReAct(
        texto,
        executor: _executor,
        onStep: (stepMsg, esDecisionLlm) {
          if (!mounted) return;
          setState(() {
            // Quitar el loader anterior
            _messages.removeWhere((m) => m.isLoading);

            if (esDecisionLlm) {
              // Burbuja "pensando": muestra qué herramienta eligió el LLM
              _messages.add(IaMessage.pensando(stepMsg));
            } else {
              // Burbuja de resultado de esa herramienta
              // (se agrega al finalizar la ejecución HTTP)
            }
            // Mostrar loading mientras se ejecuta la herramienta o el siguiente Thought
            _messages.add(IaMessage.loading());
          });
          _scrollToBottom();
        },
      );

      // Quitar loader final y mostrar todos los resultados
      setState(() {
        _messages.removeWhere((m) => m.isLoading);
        _cargando = false;
        for (final r in resultados) {
          _messages.add(
            r.exito ? IaMessage.resultado(r.mensaje) : IaMessage.error(r.mensaje),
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
                        color: (_iaOnline ? const Color(0xFF2ECC71) : const Color(0xFFE74C3C)).withOpacity(0.4)),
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
          // Selector de modo: onDevice ↔ Ollama ↔ Parser ↔ Gemini
          GestureDetector(
            onTap: () {
              setState(() {
                if (_service.modoActivo == IaMode.onDevice) {
                  _service.modoActivo = IaMode.ollama;
                } else if (_service.modoActivo == IaMode.ollama) {
                  _service.modoActivo = IaMode.local;
                } else if (_service.modoActivo == IaMode.local) {
                  _service.modoActivo = IaMode.gemini;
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
                      ? const Color(0xFF2ECC71).withOpacity(0.5)
                      : _service.modoActivo == IaMode.local
                          ? const Color(0xFF3498DB).withOpacity(0.5)
                          : const Color(0xFF6C63FF).withOpacity(0.5),
                ),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(
                  _service.modoActivo == IaMode.onDevice
                      ? Icons.phone_android_rounded
                      : _service.modoActivo == IaMode.local
                          ? Icons.code_rounded
                          : _service.modoActivo == IaMode.gemini
                              ? Icons.auto_awesome_rounded
                              : Icons.cloud_rounded,
                  size: 12,
                  color: _service.modoActivo == IaMode.onDevice
                      ? const Color(0xFF2ECC71)
                      : _service.modoActivo == IaMode.local
                          ? const Color(0xFF3498DB)
                          : _service.modoActivo == IaMode.gemini
                              ? const Color(0xFFFFB347)
                              : const Color(0xFF6C63FF),
                ),
                const SizedBox(width: 4),
                Text(
                  _service.modoActivo == IaMode.onDevice
                      ? (_fallbackActivo ? 'Parser ⚡' : 'On-Device')
                      : _service.modoActivo == IaMode.local
                          ? 'Parser'
                          : _service.modoActivo == IaMode.gemini
                              ? 'Gemini'
                              : 'Ollama',
                  style: GoogleFonts.inter(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: _service.modoActivo == IaMode.onDevice
                        ? (_fallbackActivo ? const Color(0xFFFFB347) : const Color(0xFF2ECC71))
                        : _service.modoActivo == IaMode.local
                            ? const Color(0xFF3498DB)
                            : _service.modoActivo == IaMode.gemini
                                ? const Color(0xFFFFB347)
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
          // ── Banner pipeline de voz: visible cuando STT o Whisper están activos ──
          // Muestra el flujo exacto: Voz → Texto → Modelo IA → ERP
          if (_escuchando || _whisperGrabando || _whisperTranscribiendo)
            _buildPipelineVoz(),
          Expanded(
            child: _messages.isEmpty ? _buildWelcome() : _buildChat(),
          ),
          if (!teclado) _buildEjemplos(),
          _buildInput(),
        ],
      ),
    );
  }

  // ──────────────────────────────────────────────────────────

  /// Banner que muestra el pipeline de voz activo:
  /// Voz → Texto (STT) → Modelo IA → Endpoints ERP
  ///
  /// Explicita el flujo que pidió el ingeniero:
  ///   - El modelo de audio SOLO hace voz → texto.
  ///   - Ese texto se pasa al modelo existente (ReAct + LLM) que ejecuta los endpoints.
  Widget _buildPipelineVoz() {
    final esWhisper = _whisperGrabando || _whisperTranscribiendo;
    final color = esWhisper ? const Color(0xFFFF6B35) : const Color(0xFFE74C3C);
    final colorBg = esWhisper ? const Color(0xFF1A0A00) : const Color(0xFF1A0000);
    final etapa = _whisperTranscribiendo
        ? 'Transcribiendo con Whisper...'
        : _whisperGrabando
            ? 'Grabando audio (Whisper)'
            : 'Escuchando (STT nativo)';
    final modeloNombre = _service.modoActivo == IaMode.gemini
        ? 'Gemini'
        : _service.modoActivo == IaMode.local
            ? 'Parser'
            : _service.modoActivo == IaMode.onDevice
                ? 'Gemma 2B'
                : 'Ollama';

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: colorBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            // Etapa 1: Voz
            Icon(esWhisper ? Icons.graphic_eq_rounded : Icons.mic_rounded,
                color: color, size: 14),
            const SizedBox(width: 4),
            Text(etapa,
                style: GoogleFonts.inter(
                    fontSize: 10, color: color, fontWeight: FontWeight.w600)),
            // Flecha →
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Icon(Icons.arrow_forward_rounded,
                  color: color.withValues(alpha: 0.5), size: 12),
            ),
            // Etapa 2: Texto
            const Icon(Icons.text_fields_rounded,
                color: Color(0xFF8A8AA0), size: 14),
            const SizedBox(width: 4),
            Text('Texto',
                style: GoogleFonts.inter(
                    fontSize: 10,
                    color: const Color(0xFF8A8AA0),
                    fontWeight: FontWeight.w600)),
            // Flecha →
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Icon(Icons.arrow_forward_rounded,
                  color: const Color(0xFF8A8AA0).withValues(alpha: 0.4), size: 12),
            ),
            // Etapa 3: Modelo IA
            const Icon(Icons.psychology_rounded,
                color: Color(0xFF6C63FF), size: 14),
            const SizedBox(width: 4),
            Text(modeloNombre,
                style: GoogleFonts.inter(
                    fontSize: 10,
                    color: const Color(0xFF6C63FF),
                    fontWeight: FontWeight.w600)),
            // Flecha →
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Icon(Icons.arrow_forward_rounded,
                  color: const Color(0xFF6C63FF).withValues(alpha: 0.4), size: 12),
            ),
            // Etapa 4: ERP
            const Icon(Icons.storage_rounded,
                color: Color(0xFF2ECC71), size: 14),
            const SizedBox(width: 4),
            Text('ERP',
                style: GoogleFonts.inter(
                    fontSize: 10,
                    color: const Color(0xFF2ECC71),
                    fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    ).animate().fadeIn(duration: 200.ms);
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
        border: Border.all(color: const Color(0xFF6C63FF).withOpacity(0.5)),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          const Icon(Icons.memory_rounded, color: Color(0xFF6C63FF), size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _detectando ? 'Buscando modelo...' : 'Modelo Gemma 2B no cargado',
              style: GoogleFonts.inter(
                fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white),
            ),
          ),
        ]),
        const SizedBox(height: 4),
        Text(
          _detectando
              ? 'Buscando en /storage/emulated/0/Download/...'
              : 'El archivo gemma-2-2b-it-Q4_K_M.gguf no fue encontrado.\n'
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
                  side: BorderSide(color: const Color(0xFF6C63FF).withOpacity(0.4)),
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
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF2A1A00),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFFB347).withOpacity(0.5)),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.swap_horiz_rounded, color: Color(0xFFFFB347), size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Fallback activo: usando Parser local',
              style: GoogleFonts.inter(
                fontSize: 13, fontWeight: FontWeight.w700, color: const Color(0xFFFFB347)),
            ),
          ),
        ]),
        const SizedBox(height: 6),
        Text(
          _fallbackMensaje.isNotEmpty
              ? _fallbackMensaje
              : 'El LLM on-device no pudo iniciar. Se usa el Parser Dart como respaldo.',
          style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFFBB8833)),
        ),
        const SizedBox(height: 8),
        Row(children: [
          const Icon(Icons.check_circle_outline_rounded, color: Color(0xFF2ECC71), size: 14),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              'El Parser funciona sin servidor ni modelo — tus comandos ERP siguen activos.',
              style: GoogleFonts.inter(fontSize: 10, color: const Color(0xFF8A8AA0)),
            ),
          ),
        ]),
      ]),
    ).animate().fadeIn(duration: 300.ms);
  }

  Widget _buildWelcome() {
    return SingleChildScrollView(
      physics: const ClampingScrollPhysics(),
      padding: const EdgeInsets.all(24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const SizedBox(height: 16),
        const Text('🤖', style: TextStyle(fontSize: 64)),
        const SizedBox(height: 12),
        Text(
          _service.modoActivo == IaMode.local
              ? 'Asistente ERP — NLP Local'
              : 'Asistente ERP con Gemma 2B',
          style: GoogleFonts.inter(fontSize: 17, fontWeight: FontWeight.w700, color: Colors.white),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          _service.modoActivo == IaMode.local
              ? '🟢 Modelo corriendo en el dispositivo. Sin servidor externo.'
              : 'Escribe en lenguaje natural y Gemma 2B generará el JSON para el ERP.',
          style: GoogleFonts.inter(fontSize: 12, color: const Color(0xFF8A8AA0)),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF1E1E2E),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withOpacity(0.08)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Módulos disponibles:',
                style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: const Color(0xFF8A8AA0))),
            const SizedBox(height: 8),
            ...[
              ('🧑', 'cliente', 'crear, listar, eliminar'),
              ('📦', 'producto', 'crear, listar, actualizar precio'),
              ('🏭', 'inventario', 'actualizar stock, consultar stock'),
              ('🛒', 'compra', 'registrar, listar, recibir'),
              ('💰', 'venta', 'registrar, listar, cancelar'),
            ].map((t) => Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(children: [
                Text(t.$1, style: const TextStyle(fontSize: 13)),
                const SizedBox(width: 6),
                Text('${t.$2} → ', style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: const Color(0xFF6C63FF))),
                Expanded(child: Text(t.$3, style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF8A8AA0)))),
              ]),
            )),
          ]),
        ),
        const SizedBox(height: 8),
      ]),
    ).animate().fadeIn(duration: 400.ms);
  }

  Widget _buildChat() {
    return ListView.builder(
      controller: _scrollCtrl,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      itemCount: _messages.length,
      itemBuilder: (ctx, i) {
        final msg = _messages[i];
        return _MessageBubble(message: msg)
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
              border: Border.all(color: const Color(0xFF6C63FF).withOpacity(0.3)),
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
    return Container(
      padding: EdgeInsets.fromLTRB(16, 8, 16, MediaQuery.of(context).viewInsets.bottom + 16),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E2E),
        border: Border(top: BorderSide(color: Colors.white.withOpacity(0.08))),
      ),
      child: Row(children: [
        // ── Botón Micrófono Nativo (speech_to_text) ──────────────────────────
        if (_speechDisponible)
          GestureDetector(
            onTap: _escucharVoz,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 44, height: 44,
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(
                color: _escuchando
                    ? const Color(0xFFE74C3C)
                    : const Color(0xFF2A2A3E),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _escuchando
                      ? const Color(0xFFE74C3C)
                      : Colors.white.withOpacity(0.1),
                ),
                boxShadow: _escuchando ? [
                  BoxShadow(
                    color: const Color(0xFFE74C3C).withOpacity(0.5),
                    blurRadius: 12,
                    spreadRadius: 2,
                  ),
                ] : [],
              ),
              child: Icon(
                _escuchando ? Icons.mic : Icons.mic_none_rounded,
                color: _escuchando ? Colors.white : const Color(0xFF8A8AA0),
                size: 20,
              ),
            )
            .animate(target: _escuchando ? 1 : 0)
            .scaleXY(begin: 1, end: 1.1, duration: 600.ms)
            .then()
            .scaleXY(begin: 1.1, end: 1, duration: 600.ms),
          ),
        // ── Botón Whisper (HuggingFace) ─────────────────────────────────────
        GestureDetector(
          onTap: _whisperTranscribiendo ? null : _escucharWhisper,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 44, height: 44,
            margin: const EdgeInsets.only(right: 10),
            decoration: BoxDecoration(
              color: _whisperGrabando
                  ? const Color(0xFFFF6B35)       // naranja al grabar con Whisper
                  : _whisperTranscribiendo
                      ? const Color(0xFF2A1A0A)   // oscuro mientras transcribe
                      : const Color(0xFF2A2A3E),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _whisperGrabando
                    ? const Color(0xFFFF6B35)
                    : _whisperTranscribiendo
                        ? const Color(0xFFFFB347).withOpacity(0.6)
                        : Colors.white.withOpacity(0.1),
              ),
              boxShadow: _whisperGrabando ? [
                BoxShadow(
                  color: const Color(0xFFFF6B35).withOpacity(0.5),
                  blurRadius: 12,
                  spreadRadius: 2,
                ),
              ] : [],
            ),
            child: _whisperTranscribiendo
                ? const Center(
                    child: SizedBox(
                      width: 16, height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Color(0xFFFFB347),
                      ),
                    ),
                  )
                : Stack(
                    alignment: Alignment.center,
                    children: [
                      Icon(
                        _whisperGrabando
                            ? Icons.record_voice_over_rounded
                            : Icons.graphic_eq_rounded,
                        color: _whisperGrabando
                            ? Colors.white
                            : const Color(0xFFFFB347),
                        size: 20,
                      ),
                      // Indicador de volumen durante grabación
                      if (_whisperGrabando)
                        Positioned(
                          bottom: 4,
                          child: Container(
                            width: 20 * _whisperVolumen.clamp(0.1, 1.0),
                            height: 2,
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.8),
                              borderRadius: BorderRadius.circular(1),
                            ),
                          ),
                        ),
                    ],
                  ),
          )
          .animate(target: _whisperGrabando ? 1 : 0)
          .scaleXY(begin: 1, end: 1.1, duration: 600.ms)
          .then()
          .scaleXY(begin: 1.1, end: 1, duration: 600.ms),
        ),
        // ── Campo de texto ───────────────────────────────────────────────────
        Expanded(
          child: TextField(
            controller: _ctrl,
            style: GoogleFonts.inter(color: Colors.white, fontSize: 14),
            maxLines: null,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _enviar(),
            decoration: InputDecoration(
              hintText: _escuchando
                  ? '🎤 Escuchando (STT)...'
                  : _whisperGrabando
                      ? '🎙 Grabando para Whisper...'
                      : _whisperTranscribiendo
                          ? '⏳ Transcribiendo con Whisper...'
                          : 'Escribe un prompt en lenguaje natural...',
              hintStyle: GoogleFonts.inter(
                fontSize: 13,
                color: _escuchando
                    ? const Color(0xFFE74C3C)
                    : _whisperGrabando
                        ? const Color(0xFFFF6B35)
                        : _whisperTranscribiendo
                            ? const Color(0xFFFFB347)
                            : const Color(0xFF8A8AA0),
              ),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
          ),
        ),

        const SizedBox(width: 10),
        // ── Botón Enviar ─────────────────────────────────────────────────────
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
                ? const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)))
                : const Icon(Icons.send_rounded, color: Colors.white, size: 20),
          ),
        ),
      ]),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  final IaMessage message;
  const _MessageBubble({required this.message});

  @override
  Widget build(BuildContext context) {
    if (message.isLoading) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF1E1E2E),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withOpacity(0.08)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF6C63FF))),
            const SizedBox(width: 12),
            Text('Procesando...', style: GoogleFonts.inter(fontSize: 13, color: const Color(0xFF8A8AA0))),
          ]),
        ),
      );
    }

    final isUser = message.role == MessageRole.user;
    final isError = message.role == MessageRole.error;

    if (isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(bottom: 12, left: 60),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [Color(0xFF6C63FF), Color(0xFF9B3FBF)]),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(16),
              topRight: Radius.circular(16),
              bottomLeft: Radius.circular(16),
              bottomRight: Radius.circular(4),
            ),
          ),
          child: Text(message.text, style: GoogleFonts.inter(fontSize: 14, color: Colors.white)),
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
            border: Border.all(color: const Color(0xFFE74C3C).withOpacity(0.4)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.error_outline_rounded, color: Color(0xFFE74C3C), size: 16),
            const SizedBox(width: 8),
            Flexible(child: Text(message.text, style: GoogleFonts.inter(fontSize: 13, color: const Color(0xFFE74C3C)))),
          ]),
        ),
      );
    }

    // Burbuja ámbar de THOUGHT ReAct: muestra qué herramienta eligió el LLM
    if (message.role == MessageRole.pensando) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(bottom: 6, right: 60),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFF2A2010),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFF39C12).withOpacity(0.5)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.psychology_rounded, color: Color(0xFFF39C12), size: 15),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                message.text,
                style: GoogleFonts.jetBrainsMono(
                  fontSize: 11,
                  color: const Color(0xFFF39C12),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ]),
        ),
      ).animate().fadeIn(duration: 200.ms);
    }

    // Burbuja verde de resultado de ejecución exitosa
    if (message.role == MessageRole.resultado) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(bottom: 12, right: 60),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: const Color(0xFF1A3A2A),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF2ECC71).withOpacity(0.5)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.check_circle_rounded, color: Color(0xFF2ECC71), size: 18),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                message.text,
                style: GoogleFonts.inter(fontSize: 13, color: const Color(0xFF2ECC71), fontWeight: FontWeight.w500),
              ),
            ),
          ]),
        ),
      );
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
          border: Border.all(color: const Color(0xFF6C63FF).withOpacity(0.3)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (message.hasStructuredData) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF6C63FF).withOpacity(0.1),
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
                child: Divider(color: Colors.white.withOpacity(0.07), height: 1),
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

