import '../../models/cliente.dart';

/// Contrato del servicio de clientes.
/// Principio D: los executors dependen de esta abstracción, no de la implementación concreta.
/// Principio I: solo expone operaciones de clientes, sin mezclar responsabilidades.
abstract class IClientesService {
  Future<List<Cliente>> listar();
  Future<Cliente> obtener(String id);
  Future<Cliente> crear(Cliente cliente);
  Future<Cliente> actualizar(String id, Map<String, dynamic> campos);
  Future<void> eliminar(String id);
}
