export 'executors/tool_action_result.dart';

import 'clientes_service.dart';
import 'productos_service.dart';
import 'inventario_service.dart';
import 'compras_service.dart';
import 'ventas_service.dart';
import 'executors/tool_action_result.dart';
import 'executors/base_executor.dart';
import 'executors/sistema_executor.dart';
import 'executors/cliente_executor.dart';
import 'executors/producto_executor.dart';
import 'executors/inventario_executor.dart';
import 'executors/compra_executor.dart';
import 'executors/venta_executor.dart';

/// Principio O: abierto para extensión (añadir executor al mapa),
/// cerrado para modificación (no tocar este archivo al agregar dominios).
class ToolActionExecutor {
  late final Map<String, BaseToolExecutor> _executors;

  ToolActionExecutor() {
    final clientes  = ClientesService();
    final productos = ProductosService();
    _executors = {
      'sistema':    const SistemaExecutor(),
      'cliente':    ClienteExecutor(clientes),
      'producto':   ProductoExecutor(productos),
      'inventario': InventarioExecutor(InventarioService(), productos),
      'compra':     CompraExecutor(ComprasService(), productos),
      'venta':      VentaExecutor(VentasService(), productos, clientes),
    };
  }

  /// Ejecuta un Tool Action y retorna el resultado.
  Future<ToolActionResult> ejecutar(Map<String, dynamic> action) async {
    final tool    = (action['tool']    ?? '').toString().toLowerCase();
    final act     = (action['action']  ?? '').toString().toLowerCase();
    final payload = Map<String, dynamic>.from(action['payload'] ?? {});

    final executor = _executors[tool];
    if (executor == null) {
      return ToolActionResult.error('Tool desconocido: "$tool"');
    }

    try {
      final result = await executor.ejecutar(act, payload);
      return result.withSource(action);
    } catch (e) {
      return ToolActionResult.error(
        e.toString()
            .replaceFirst('Exception: ', '')
            .replaceFirst('FormatException: ', ''),
      );
    }
  }

  /// Ejecuta múltiples Tool Actions en secuencia.
  Future<List<ToolActionResult>> ejecutarLista(
      List<Map<String, dynamic>> actions) async {
    final resultados = <ToolActionResult>[];
    for (final action in actions) {
      resultados.add(await ejecutar(action));
    }
    return resultados;
  }
}
