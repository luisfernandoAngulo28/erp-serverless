import 'tool_action_result.dart';

/// Contrato base para todos los executors de dominio.
///
/// Principio D: ToolActionExecutor depende de esta abstracción, no de las clases concretas.
/// Principio L: cualquier executor concreto puede sustituir a BaseToolExecutor sin romper el sistema.
/// Principio O: agregar un nuevo módulo ERP = crear nueva subclase + registrarla, sin tocar el core.
abstract class BaseToolExecutor {
  /// Ejecuta la acción [action] con los datos [payload] del dominio correspondiente.
  Future<ToolActionResult> ejecutar(String action, Map<String, dynamic> payload);
}
