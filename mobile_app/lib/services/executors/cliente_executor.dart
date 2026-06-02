import '../../models/cliente.dart';
import '../../utils/erp_utils.dart';
import '../interfaces/i_clientes_service.dart';
import 'base_executor.dart';
import 'tool_action_result.dart';

/// Principio S: solo maneja acciones del dominio "cliente".
/// Principio D: depende de IClientesService (abstracción), no de ClientesService (concreto).
class ClienteExecutor implements BaseToolExecutor {
  final IClientesService _clientes;

  const ClienteExecutor(this._clientes);

  @override
  Future<ToolActionResult> ejecutar(
      String action, Map<String, dynamic> payload) async {
    switch (action) {
      case 'crear':
        return _crear(payload);
      case 'listar':
        return _listar();
      case 'actualizar':
        return _actualizar(payload);
      case 'eliminar':
        return _eliminar(payload);
      default:
        return ToolActionResult.error('Acción de cliente no reconocida: "$action"');
    }
  }

  Future<ToolActionResult> _crear(Map<String, dynamic> p) async {
    final nombre   = (p['nombre']   ?? p['name']     ?? '').toString().trim();
    final apellido = (p['apellido'] ?? p['lastname']  ?? '').toString().trim();

    String email = (p['email'] ?? '').toString().trim();
    if (email.isEmpty) {
      final n = nombre.toLowerCase().replaceAll(' ', '');
      final a = apellido.toLowerCase().replaceAll(' ', '');
      email = a.isNotEmpty ? '$n.$a@erp.local' : '$n@erp.local';
    }

    String telefono = (p['telefono'] ?? p['phone'] ?? p['tel'] ?? '').toString().trim();
    if (telefono.isEmpty) telefono = '00000000';

    final creado = await _clientes.crear(Cliente(
      id: '', nombre: nombre, apellido: apellido, email: email, telefono: telefono,
    ));
    return ToolActionResult.ok(
      '✅ Cliente "${creado.nombre} ${creado.apellido}" creado exitosamente.',
      creado.toJson(),
    );
  }

  Future<ToolActionResult> _listar() async {
    final lista = await _clientes.listar();
    return ToolActionResult.ok(
      '📋 ${lista.length} cliente(s) encontrado(s).',
      {'total': lista.length, 'clientes': lista.map((c) => c.toJson()).toList()},
    );
  }

  Future<ToolActionResult> _actualizar(Map<String, dynamic> p) async {
    final nombreBusq = (p['nombre'] ?? '').toString().trim();
    if (nombreBusq.isEmpty) {
      return ToolActionResult.error('Indica el nombre del cliente a actualizar.');
    }
    final encontrado = await _resolverPorNombre(nombreBusq);
    if (encontrado == null) {
      return ToolActionResult.error('Cliente "$nombreBusq" no encontrado.');
    }
    final cambios = <String, dynamic>{
      if ((p['nuevoNombre']    ?? '').toString().isNotEmpty) 'nombre':   p['nuevoNombre'],
      if ((p['nuevoApellido'] ?? '').toString().isNotEmpty) 'apellido': p['nuevoApellido'],
      if ((p['nuevoEmail']    ?? '').toString().isNotEmpty) 'email':    p['nuevoEmail'],
      if ((p['nuevoTelefono'] ?? '').toString().isNotEmpty) 'telefono': p['nuevoTelefono'],
    };
    if (cambios.isEmpty) {
      return ToolActionResult.error(
        'Indica qué deseas cambiar.\nEjemplo: "Actualizar email de ${encontrado.nombre} a nuevo@email.com"');
    }
    await _clientes.actualizar(encontrado.id, cambios);
    return ToolActionResult.ok(
      '✅ Cliente "${encontrado.nombre} ${encontrado.apellido}" actualizado (${cambios.keys.join(", ")}).',
    );
  }

  Future<ToolActionResult> _eliminar(Map<String, dynamic> p) async {
    final id = (p['id'] ?? '').toString().trim();
    if (id.isNotEmpty) {
      await _clientes.eliminar(id);
      return ToolActionResult.ok('🗑️ Cliente eliminado correctamente.');
    }
    final nombre = (p['nombre'] ?? '').toString().trim();
    if (nombre.isEmpty) {
      return ToolActionResult.error('Indica el nombre o ID del cliente a eliminar.');
    }
    final encontrado = await _resolverPorNombre(nombre);
    if (encontrado == null) {
      return ToolActionResult.error('Cliente "$nombre" no encontrado.');
    }
    await _clientes.eliminar(encontrado.id);
    return ToolActionResult.ok(
      '🗑️ Cliente "${encontrado.nombre} ${encontrado.apellido}" eliminado.');
  }

  Future<Cliente?> _resolverPorNombre(String nombre) async {
    final norm = ErpUtils.normalizar(nombre);
    final lista = await _clientes.listar();
    for (final c in lista) {
      if (ErpUtils.normalizar(c.nombre) == norm ||
          ErpUtils.normalizar(c.apellido) == norm) return c;
    }
    for (final c in lista) {
      final full = ErpUtils.normalizar('${c.nombre} ${c.apellido}');
      if (full.contains(norm) || norm.contains(ErpUtils.normalizar(c.nombre))) return c;
    }
    return null;
  }
}
