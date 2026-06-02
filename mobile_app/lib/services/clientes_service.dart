import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';
import '../models/cliente.dart';
import 'interfaces/i_clientes_service.dart';

class ClientesService implements IClientesService {
  static const _timeout = Duration(seconds: 15);

  @override
  Future<List<Cliente>> listar() async {
    final res = await http.get(
      Uri.parse(ApiConfig.clientes),
      headers: ApiConfig.headers,
    ).timeout(_timeout);
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      final lista = data['clientes'] as List? ?? [];
      return lista.map((e) => Cliente.fromJson(e)).toList();
    }
    throw Exception('Error al listar clientes: ${res.statusCode}');
  }

  @override
  Future<Cliente> obtener(String id) async {
    final res = await http.get(
      Uri.parse(ApiConfig.clienteById(id)),
      headers: ApiConfig.headers,
    ).timeout(_timeout);
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      return Cliente.fromJson(data['cliente']);
    }
    throw Exception('Cliente no encontrado');
  }

  @override
  Future<Cliente> crear(Cliente cliente) async {
    final res = await http.post(
      Uri.parse(ApiConfig.clientes),
      headers: ApiConfig.headers,
      body: jsonEncode(cliente.toJson()),
    ).timeout(_timeout);
    if (res.statusCode == 201) {
      final data = jsonDecode(res.body);
      return Cliente.fromJson(data['cliente']);
    }
    final err = jsonDecode(res.body);
    throw Exception(err['error']?['message'] ?? 'Error al crear cliente');
  }

  @override
  Future<Cliente> actualizar(String id, Map<String, dynamic> campos) async {
    final res = await http.put(
      Uri.parse(ApiConfig.clienteById(id)),
      headers: ApiConfig.headers,
      body: jsonEncode(campos),
    ).timeout(_timeout);
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      return Cliente.fromJson(data['cliente']);
    }
    final err = jsonDecode(res.body);
    throw Exception(err['error']?['message'] ?? 'Error al actualizar');
  }

  @override
  Future<void> eliminar(String id) async {
    final res = await http.delete(
      Uri.parse(ApiConfig.clienteById(id)),
      headers: ApiConfig.headers,
    ).timeout(_timeout);
    if (res.statusCode != 200) {
      throw Exception('Error al eliminar cliente: ${res.statusCode}');
    }
  }
}
