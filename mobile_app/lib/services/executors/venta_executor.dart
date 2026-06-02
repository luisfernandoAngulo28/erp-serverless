import '../../models/cliente.dart';
import '../../utils/erp_utils.dart';
import '../../services/ventas_service.dart';
import '../interfaces/i_clientes_service.dart';
import '../interfaces/i_productos_service.dart';
import 'base_executor.dart';
import 'tool_action_result.dart';

/// Principio S: solo maneja acciones del dominio "venta".
/// Principio D: depende de abstracciones IClientesService e IProductosService.
class VentaExecutor implements BaseToolExecutor {
  final VentasService _ventas;
  final IProductosService _productos;
  final IClientesService _clientes;

  const VentaExecutor(this._ventas, this._productos, this._clientes);

  @override
  Future<ToolActionResult> ejecutar(
      String action, Map<String, dynamic> payload) async {
    switch (action) {
      case 'registrar':
        return _registrar(payload);
      case 'listar':
        return _listar();
      case 'cancelar':
        return _cancelar(payload);
      case 'reporte':
        return _reporte();
      default:
        return ToolActionResult.error('Acción de venta no reconocida: "$action"');
    }
  }

  Future<ToolActionResult> _registrar(Map<String, dynamic> p) async {
    final nombreProd = (p['producto'] ?? p['nombre'] ?? '').toString().trim();
    if (nombreProd.isEmpty) {
      return ToolActionResult.error('Se requiere el nombre del producto.');
    }
    final listaProd = await _productos.listar();
    final prod      = ErpUtils.buscarProducto(nombreProd, listaProd);
    if (prod == null) {
      final nombres = listaProd.map((x) => x.nombre).join(', ');
      return ToolActionResult.error(
        'Producto "$nombreProd" no encontrado.\nDisponibles: $nombres');
    }

    String? clienteId = (p['clienteId'] ?? p['cliente_id'])?.toString();
    if (clienteId == null || clienteId.isEmpty) {
      final nomCli = (p['clienteNombre'] ?? p['customer'] ?? '').toString().trim();
      if (nomCli.isNotEmpty) {
        final cli = await _resolverClientePorNombre(nomCli);
        clienteId = cli?.id;
      }
    }
    if (clienteId == null || clienteId.isEmpty) {
      final clientes = await _clientes.listar();
      if (clientes.isEmpty) {
        return ToolActionResult.error(
          'Para registrar una venta necesitas un cliente.\n'
          'Primero crea uno: "Registrar cliente Juan Perez"');
      }
      final nombresC = clientes.map((c) => '${c.nombre} ${c.apellido}').join(', ');
      return ToolActionResult.error(
        'Para la venta necesitas indicar el cliente.\n'
        'Ejemplo: "Venta de ${prod.nombre} ${p['cantidad'] ?? 1} unidades para Juan Perez"\n'
        'Clientes disponibles: $nombresC');
    }

    final cantidad = ErpUtils.toInt(p['cantidad']);
    final venta = await _ventas.crear({
      'clienteId': clienteId,
      'productos': [{'productoId': prod.id, 'cantidad': cantidad}],
    });
    final nomCliLabel = (p['clienteNombre'] ?? p['customer'] ?? '').toString().trim();
    final cliMsg = nomCliLabel.isNotEmpty ? ' para "$nomCliLabel"' : '';
    return ToolActionResult.ok(
      '✅ Venta de "${prod.nombre}"$cliMsg — $cantidad uds. registrada.',
      venta.toJson(),
    );
  }

  Future<ToolActionResult> _listar() async {
    final lista = await _ventas.listar();
    return ToolActionResult.ok(
      '💰 ${lista.length} venta(s) encontrada(s).',
      {'total': lista.length},
    );
  }

  Future<ToolActionResult> _cancelar(Map<String, dynamic> p) async {
    final id = (p['id'] ?? '').toString().trim();
    if (id.isEmpty) {
      return ToolActionResult.error('Se requiere el ID de la venta.');
    }
    await _ventas.cancelar(id);
    return ToolActionResult.ok('✅ Venta cancelada correctamente.');
  }

  Future<ToolActionResult> _reporte() async {
    final rep = await _ventas.reportes();
    return ToolActionResult.ok('📊 Reporte generado.', rep);
  }

  Future<Cliente?> _resolverClientePorNombre(String nombreBusq) async {
    if (nombreBusq.isEmpty) return null;
    final norm  = ErpUtils.normalizar(nombreBusq);
    final lista = await _clientes.listar();
    for (final c in lista) {
      if (ErpUtils.normalizar(c.nombre)   == norm) return c;
      if (ErpUtils.normalizar(c.apellido) == norm) return c;
    }
    for (final c in lista) {
      final full = ErpUtils.normalizar('${c.nombre} ${c.apellido}');
      if (full.contains(norm) || norm.contains(ErpUtils.normalizar(c.nombre))) return c;
    }
    return null;
  }
}
