import 'dart:convert';

enum MessageRole { user, assistant, error, resultado, pensando }

class IaMessage {
  final String id;
  final MessageRole role;
  final String text;
  final Map<String, dynamic>? parsedJson;
  final List<Map<String, dynamic>>? parsedJsonList; // multi-intent
  final Map<String, dynamic>? actionJson;   // pensando: {tool, action, payload}
  final Map<String, dynamic>? sourceAction; // resultado: acción que lo originó
  final bool isVoice;   // true si el mensaje de usuario vino por micrófono
  final DateTime timestamp;
  final bool isLoading;
  final int? elapsedMs; // tiempo de inferencia LLM en ms (solo pensando)

  IaMessage({
    required this.id,
    required this.role,
    required this.text,
    this.parsedJson,
    this.parsedJsonList,
    this.actionJson,
    this.sourceAction,
    this.isVoice = false,
    DateTime? timestamp,
    this.isLoading = false,
    this.elapsedMs,
  }) : timestamp = timestamp ?? DateTime.now();

  factory IaMessage.user(String text, {bool isVoice = false}) => IaMessage(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        role: MessageRole.user,
        text: text,
        isVoice: isVoice,
      );

  factory IaMessage.loading() => IaMessage(
        id: 'loading',
        role: MessageRole.assistant,
        text: '',
        isLoading: true,
      );

  factory IaMessage.fromResponse(String jsonText) {
    Map<String, dynamic>? parsed;
    List<Map<String, dynamic>>? parsedList;

    try {
      final decoded = jsonDecode(jsonText);
      if (decoded is List) {
        final lista = decoded
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .where((e) =>
                e['tool'] != null &&
                e['tool'].toString().isNotEmpty &&
                e['tool'].toString() != 'desconocido')
            .toList();

        if (lista.isNotEmpty) {
          parsedList = lista;
        }
      } else if (decoded is Map<String, dynamic>) {
        final tool = decoded['tool']?.toString() ?? '';
        if (tool.isNotEmpty && tool != 'desconocido') {
          parsed = decoded;
        }
      }
    } catch (_) {}

    return IaMessage(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      role: MessageRole.assistant,
      text: jsonText,
      parsedJson: parsed,
      parsedJsonList: parsedList,
    );
  }

  factory IaMessage.error(String message) => IaMessage(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        role: MessageRole.error,
        text: message,
      );

  factory IaMessage.resultado(String mensaje, {Map<String, dynamic>? sourceAction}) => IaMessage(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        role: MessageRole.resultado,
        text: mensaje,
        sourceAction: sourceAction,
      );

  factory IaMessage.pensando(String mensaje, {Map<String, dynamic>? actionJson, int? elapsedMs}) => IaMessage(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        role: MessageRole.pensando,
        text: mensaje,
        actionJson: actionJson,
        elapsedMs: elapsedMs,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'role': role.name,
        'text': text,
        if (parsedJson != null)     'parsedJson': parsedJson,
        if (parsedJsonList != null) 'parsedJsonList': parsedJsonList,
        if (actionJson != null)     'actionJson': actionJson,
        if (sourceAction != null)   'sourceAction': sourceAction,
        'isVoice': isVoice,
        'timestamp': timestamp.toIso8601String(),
      };

  factory IaMessage.fromJson(Map<String, dynamic> json) => IaMessage(
        id: json['id'] ?? DateTime.now().millisecondsSinceEpoch.toString(),
        role: MessageRole.values.firstWhere(
          (r) => r.name == json['role'],
          orElse: () => MessageRole.assistant,
        ),
        text: json['text'] ?? '',
        parsedJson: json['parsedJson'] != null
            ? Map<String, dynamic>.from(json['parsedJson'] as Map)
            : null,
        parsedJsonList: json['parsedJsonList'] != null
            ? (json['parsedJsonList'] as List)
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList()
            : null,
        actionJson: json['actionJson'] != null
            ? Map<String, dynamic>.from(json['actionJson'] as Map)
            : null,
        sourceAction: json['sourceAction'] != null
            ? Map<String, dynamic>.from(json['sourceAction'] as Map)
            : null,
        isVoice: json['isVoice'] as bool? ?? false,
        timestamp: json['timestamp'] != null
            ? DateTime.tryParse(json['timestamp'] as String) ?? DateTime.now()
            : DateTime.now(),
      );

  bool get hasStructuredData => parsedJson != null || parsedJsonList != null;
  bool get hasMultipleActions =>
      parsedJsonList != null && parsedJsonList!.length > 1;

  String get actionLabel {
    if (parsedJsonList != null) {
      if (parsedJsonList!.length > 1) {
        return '${parsedJsonList!.length} acciones detectadas';
      }
      if (parsedJsonList!.isNotEmpty) {
        final tool = parsedJsonList!.first['tool'] ?? '';
        final action = parsedJsonList!.first['action'] ?? '';
        return '$tool → $action';
      }
    }
    if (parsedJson == null) return '';
    final tool = parsedJson!['tool'] ?? '';
    final action = parsedJson!['action'] ?? '';
    return '$tool → $action';
  }
}
