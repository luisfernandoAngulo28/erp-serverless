import 'base_executor.dart';
import 'tool_action_result.dart';

/// Principio S: solo maneja acciones del dominio "sistema" (ayuda, info).
class SistemaExecutor implements BaseToolExecutor {
  const SistemaExecutor();

  @override
  Future<ToolActionResult> ejecutar(
      String action, Map<String, dynamic> payload) async {
    switch (action) {
      case 'ayuda':
        return ToolActionResult.ok(
          '🤖 Comandos disponibles:\n\n'
          '👤 Clientes: registrar · listar · actualizar · eliminar\n'
          '📦 Productos: crear · listar · actualizar precio · eliminar\n'
          '🏭 Inventario: actualizar stock · consultar stock · movimientos\n'
          '🛒 Compras: registrar · listar · recibir\n'
          '💰 Ventas: registrar · listar · cancelar\n\n'
          'Ejemplos:\n'
          '• "Registrar cliente Maria Lopez"\n'
          '• "Crear producto arroz precio Bs 15 stock 100"\n'
          '• "Venta de arroz 5 unidades para Maria"\n'
          '• "Actualizar stock de azucar a 200"\n'
          '• "Listar todos los productos"',
        );
      default:
        return ToolActionResult.error('Acción de sistema no reconocida: "$action"');
    }
  }
}
