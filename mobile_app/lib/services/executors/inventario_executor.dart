import '../../utils/erp_utils.dart';
import '../../services/inventario_service.dart';
import '../interfaces/i_productos_service.dart';
import 'base_executor.dart';
import 'tool_action_result.dart';

/// Principio S: solo maneja acciones del dominio "inventario".
/// Principio D: depende de IProductosService e InventarioService por constructor.
class InventarioExecutor implements BaseToolExecutor {
  final InventarioService _inventario;
  final IProductosService _productos;

  const InventarioExecutor(this._inventario, this._productos);

  @override
  Future<ToolActionResult> ejecutar(
      String action, Map<String, dynamic> payload) async {
    switch (action) {
      case 'actualizar_stock':
        return _actualizarStock(payload);
      case 'consultar_stock':
        return _consultarStock(payload);
      case 'listar_movimientos':
        return _listarMovimientos();
      case 'listar_alertas':
        return _listarAlertas();
      default:
        return ToolActionResult.error('Acción de inventario no reconocida: "$action"');
    }
  }

  Future<ToolActionResult> _actualizarStock(Map<String, dynamic> p) async {
    final nombreBusq = (p['producto'] ?? p['nombre'] ?? '').toString().trim();
    if (nombreBusq.isEmpty) {
      return ToolActionResult.error('Indica el nombre del producto.');
    }
    final cantidad = ErpUtils.toInt(p['cantidad']);
    final lista    = await _productos.listar();
    final prod     = ErpUtils.buscarProducto(nombreBusq, lista);
    if (prod == null) {
      final nombres = lista.map((p) => p.nombre).join(', ');
      return ToolActionResult.error(
        'Producto "$nombreBusq" no encontrado.\nProductos disponibles: $nombres');
    }
    await _inventario.actualizarStock(productoId: prod.id, cantidad: cantidad);
    return ToolActionResult.ok(
      '✅ Stock de "${prod.nombre}" actualizado a $cantidad unidades.');
  }

  Future<ToolActionResult> _consultarStock(Map<String, dynamic> p) async {
    final nombreBusq = (p['producto'] ?? p['nombre'] ?? '').toString().trim();
    if (nombreBusq.isEmpty) {
      return ToolActionResult.error('Indica el nombre del producto.');
    }
    final lista = await _productos.listar();
    final prod  = ErpUtils.buscarProducto(nombreBusq, lista);
    if (prod == null) {
      final nombres = lista.map((p) => p.nombre).join(', ');
      return ToolActionResult.error(
        'Producto "$nombreBusq" no encontrado.\nProductos disponibles: $nombres');
    }
    final inv = await _inventario.consultarStock(prod.id);
    return ToolActionResult.ok(
      '📊 Stock de "${prod.nombre}": ${inv.cantidadActual} unidades.',
      inv.toJson(),
    );
  }

  Future<ToolActionResult> _listarMovimientos() async {
    final movs = await _inventario.listarMovimientos();
    return ToolActionResult.ok(
      '📋 ${movs.length} movimiento(s) registrado(s).',
      {'total': movs.length},
    );
  }

  Future<ToolActionResult> _listarAlertas() async {
    final alertas = await _inventario.listarAlertas();
    return ToolActionResult.ok(
      '⚠️ ${alertas.length} alerta(s) de stock bajo.',
      {'total': alertas.length},
    );
  }
}
