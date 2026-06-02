import '../../utils/erp_utils.dart';
import '../../models/producto.dart';
import '../interfaces/i_productos_service.dart';
import 'base_executor.dart';
import 'tool_action_result.dart';

/// Principio S: solo maneja acciones del dominio "producto".
/// Principio D: depende de IProductosService (abstracción).
class ProductoExecutor implements BaseToolExecutor {
  final IProductosService _productos;

  const ProductoExecutor(this._productos);

  @override
  Future<ToolActionResult> ejecutar(
      String action, Map<String, dynamic> payload) async {
    switch (action) {
      case 'crear':
        return _crear(payload);
      case 'listar':
        return _listar();
      case 'actualizar_precio':
        return _actualizarPrecio(payload);
      case 'eliminar':
        return _eliminar(payload);
      default:
        return ToolActionResult.error('Acción de producto no reconocida: "$action"');
    }
  }

  Future<ToolActionResult> _crear(Map<String, dynamic> p) async {
    final producto = Producto(
      id: '',
      nombre: (p['nombre'] ?? p['name'] ?? p['producto'] ?? '').toString().trim(),
      descripcion: (p['descripcion'] ?? '').toString(),
      precio: ErpUtils.toDouble(p['precio']),
      stock: ErpUtils.toInt(p['stock']),
      categoria: (p['categoria'] ?? 'General').toString(),
    );
    final creado = await _productos.crear(producto);
    return ToolActionResult.ok(
      '✅ Producto "${creado.nombre}" creado a Bs ${creado.precio} (stock: ${creado.stock}).',
      creado.toJson(),
    );
  }

  Future<ToolActionResult> _listar() async {
    final lista = await _productos.listar();
    return ToolActionResult.ok(
      '📦 ${lista.length} producto(s) encontrado(s).',
      {'total': lista.length, 'productos': lista.map((p) => p.toJson()).toList()},
    );
  }

  Future<ToolActionResult> _actualizarPrecio(Map<String, dynamic> p) async {
    final nombreBusq = (p['producto'] ?? p['nombre'] ?? '').toString().trim();
    if (nombreBusq.isEmpty) {
      return ToolActionResult.error('Indica el nombre del producto.');
    }
    final precio = ErpUtils.toDouble(p['precio']);
    final lista  = await _productos.listar();
    final prod   = ErpUtils.buscarProducto(nombreBusq, lista);
    if (prod == null) {
      final nombres = lista.map((p) => p.nombre).join(', ');
      return ToolActionResult.error(
        'Producto "$nombreBusq" no encontrado.\nProductos disponibles: $nombres');
    }
    await _productos.actualizar(prod.id, {'precio': precio});
    return ToolActionResult.ok(
      '✅ Precio de "${prod.nombre}" actualizado a Bs $precio.');
  }

  Future<ToolActionResult> _eliminar(Map<String, dynamic> p) async {
    final id = (p['id'] ?? '').toString().trim();
    if (id.isEmpty) {
      return ToolActionResult.error('Se requiere el ID del producto.');
    }
    await _productos.eliminar(id);
    return ToolActionResult.ok('🗑️ Producto eliminado correctamente.');
  }
}
