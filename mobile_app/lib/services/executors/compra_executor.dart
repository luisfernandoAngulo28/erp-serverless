import '../../utils/erp_utils.dart';
import '../../services/compras_service.dart';
import '../interfaces/i_productos_service.dart';
import 'base_executor.dart';
import 'tool_action_result.dart';

/// Principio S: solo maneja acciones del dominio "compra".
/// Principio D: depende de ComprasService e IProductosService por constructor.
class CompraExecutor implements BaseToolExecutor {
  final ComprasService _compras;
  final IProductosService _productos;

  const CompraExecutor(this._compras, this._productos);

  @override
  Future<ToolActionResult> ejecutar(
      String action, Map<String, dynamic> payload) async {
    switch (action) {
      case 'registrar':
        return _registrar(payload);
      case 'listar':
        return _listar();
      case 'recibir':
        return _recibir(payload);
      default:
        return ToolActionResult.error('Acción de compra no reconocida: "$action"');
    }
  }

  Future<ToolActionResult> _registrar(Map<String, dynamic> p) async {
    final nombreProd = (p['producto'] ?? p['nombre'] ?? '').toString().trim();
    if (nombreProd.isEmpty) {
      return ToolActionResult.error('Se requiere el nombre del producto.');
    }
    final lista = await _productos.listar();
    final prod  = ErpUtils.buscarProducto(nombreProd, lista);
    if (prod == null) {
      final nombres = lista.map((x) => x.nombre).join(', ');
      return ToolActionResult.error(
        'Producto "$nombreProd" no encontrado.\nDisponibles: $nombres\n\n'
        'Crea el producto primero: "Crear producto $nombreProd precio Bs XX"');
    }
    final proveedor = (p['proveedor'] ?? p['supplier'] ?? '').toString().trim();
    final cantidad  = ErpUtils.toInt(p['cantidad']);
    final precio    = ErpUtils.toDouble(p['precio']);

    final compra = await _compras.crear({
      'proveedor': proveedor.isNotEmpty ? proveedor : 'Sin especificar',
      'productos': [
        {'productoId': prod.id, 'cantidad': cantidad, 'precioUnitario': precio}
      ],
      'observaciones': p['observaciones'] ?? '',
    });
    return ToolActionResult.ok(
      '✅ Compra de "${prod.nombre}" — $cantidad uds a Bs $precio c/u. '
      'Total: ${(cantidad * precio).toStringAsFixed(2)}.',
      compra.toJson(),
    );
  }

  Future<ToolActionResult> _listar() async {
    final lista = await _compras.listar();
    return ToolActionResult.ok(
      '🛒 ${lista.length} compra(s) encontrada(s).',
      {'total': lista.length},
    );
  }

  Future<ToolActionResult> _recibir(Map<String, dynamic> p) async {
    final id = (p['id'] ?? '').toString().trim();
    if (id.isEmpty) {
      return ToolActionResult.error('Se requiere el ID de la compra.');
    }
    await _compras.recibirCompra(id);
    return ToolActionResult.ok('✅ Compra marcada como recibida.');
  }
}
