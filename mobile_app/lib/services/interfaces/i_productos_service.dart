import '../../models/producto.dart';

/// Contrato del servicio de productos.
/// Principio D: los executors dependen de esta abstracción, no de la implementación concreta.
/// Principio I: solo expone operaciones de productos, sin mezclar responsabilidades.
abstract class IProductosService {
  Future<List<Producto>> listar();
  Future<Producto> obtener(String id);
  Future<Producto> crear(Producto producto);
  Future<void> actualizar(String id, Map<String, dynamic> campos);
  Future<void> eliminar(String id);
}
