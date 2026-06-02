/// Resultado de ejecutar un Tool Action.
/// Archivo propio — principio S: una sola responsabilidad, transportar el resultado.
class ToolActionResult {
  final bool exito;
  final String mensaje;
  final Map<String, dynamic>? data;
  final Map<String, dynamic>? sourceAction;

  const ToolActionResult({
    required this.exito,
    required this.mensaje,
    this.data,
    this.sourceAction,
  });

  factory ToolActionResult.ok(String msg, [Map<String, dynamic>? data]) =>
      ToolActionResult(exito: true, mensaje: msg, data: data);

  factory ToolActionResult.error(String msg) =>
      ToolActionResult(exito: false, mensaje: msg);

  ToolActionResult withSource(Map<String, dynamic> action) => ToolActionResult(
        exito: exito,
        mensaje: mensaje,
        data: data,
        sourceAction: action,
      );
}
