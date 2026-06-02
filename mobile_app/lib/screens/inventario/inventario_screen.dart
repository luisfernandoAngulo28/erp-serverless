import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import '../../config/api_config.dart';
import '../../models/producto.dart';
import '../../services/productos_service.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/skeleton_card.dart';

class InventarioScreen extends StatefulWidget {
  const InventarioScreen({super.key});

  @override
  State<InventarioScreen> createState() => _InventarioScreenState();
}

class _InventarioScreenState extends State<InventarioScreen>
    with SingleTickerProviderStateMixin {
  final _productosService = ProductosService();

  late TabController _tab;
  List<dynamic>  _inventario  = [];
  List<dynamic>  _alertas     = [];
  List<dynamic>  _movimientos = [];
  List<Producto> _productos   = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 3, vsync: this);
    _cargar();
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    setState(() { _loading = true; _error = null; });
    try {
      final results = await Future.wait([
        http.get(Uri.parse(ApiConfig.inventario),           headers: ApiConfig.headers),
        http.get(Uri.parse(ApiConfig.inventarioAlertas),    headers: ApiConfig.headers),
        http.get(Uri.parse(ApiConfig.inventarioMovimientos),headers: ApiConfig.headers),
        _productosService.listar(),
      ]);
      setState(() {
        _inventario  = jsonDecode((results[0] as http.Response).body)['inventario']  ?? [];
        _alertas     = jsonDecode((results[1] as http.Response).body)['alertas']     ?? [];
        _movimientos = jsonDecode((results[2] as http.Response).body)['movimientos'] ?? [];
        _productos   = results[3] as List<Producto>;
        _loading     = false;
      });
    } catch (e) {
      setState(() { _error = e.toString(); _loading = false; });
    }
  }

  String _nombreProducto(String? id) {
    if (id == null || id.isEmpty) return 'Desconocido';
    try {
      return _productos.firstWhere((p) => p.id == id).nombre;
    } catch (_) {
      return id.length > 8 ? '${id.substring(0, 8)}…' : id;
    }
  }

  Future<void> _registrarMovimiento() async {
    Producto? productoSel;
    String tipo = 'entrada';
    final cantidadCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: const Color(0xFF1E1E2E),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Movimiento de Inventario',
              style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w700)),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            // Tipo de movimiento
            DropdownButtonFormField<String>(
              value: tipo,
              dropdownColor: const Color(0xFF2A2A3E),
              decoration: InputDecoration(
                labelText: 'Tipo',
                labelStyle: GoogleFonts.inter(color: const Color(0xFF8A8AA0)),
              ),
              items: ['entrada', 'salida'].map((t) => DropdownMenuItem(
                value: t,
                child: Row(children: [
                  Icon(
                    t == 'entrada' ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
                    size: 16,
                    color: t == 'entrada' ? const Color(0xFF2ECC71) : const Color(0xFFE74C3C),
                  ),
                  const SizedBox(width: 8),
                  Text(t.toUpperCase(),
                      style: GoogleFonts.inter(
                          color: t == 'entrada' ? const Color(0xFF2ECC71) : const Color(0xFFE74C3C),
                          fontWeight: FontWeight.w600, fontSize: 13)),
                ]),
              )).toList(),
              onChanged: (v) => setS(() => tipo = v!),
            ),
            const SizedBox(height: 12),
            // Dropdown productos
            DropdownButtonFormField<Producto>(
              value: productoSel,
              dropdownColor: const Color(0xFF2A2A3E),
              decoration: InputDecoration(
                labelText: 'Producto',
                labelStyle: GoogleFonts.inter(color: const Color(0xFF8A8AA0)),
              ),
              items: _productos.map((p) => DropdownMenuItem(
                value: p,
                child: Text('${p.nombre}  ·  stock: ${p.stock}',
                    style: GoogleFonts.inter(color: Colors.white, fontSize: 13)),
              )).toList(),
              onChanged: (v) => setS(() => productoSel = v),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: cantidadCtrl,
              keyboardType: TextInputType.number,
              style: GoogleFonts.inter(color: Colors.white),
              decoration: InputDecoration(
                labelText: 'Cantidad',
                labelStyle: GoogleFonts.inter(color: const Color(0xFF8A8AA0)),
              ),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            ElevatedButton(
              onPressed: productoSel == null ? null : () async {
                final cantidad = int.tryParse(cantidadCtrl.text.trim()) ?? 0;
                if (cantidad <= 0) return;
                try {
                  final res = await http.post(
                    Uri.parse(ApiConfig.inventarioMovimiento),
                    headers: ApiConfig.headers,
                    body: jsonEncode({
                      'productoId': productoSel!.id,
                      'tipo': tipo,
                      'cantidad': cantidad,
                    }),
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (res.statusCode == 201 || res.statusCode == 200) {
                    _cargar();
                    if (mounted) AppSnackbar.exito(context, 'Movimiento registrado');
                  } else {
                    if (mounted) AppSnackbar.error(context, 'Error del servidor: ${res.statusCode}');
                  }
                } catch (e) {
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) AppSnackbar.error(context, e.toString());
                }
              },
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE67E22)),
              child: const Text('Registrar'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Inventario'),
        leading: const BackButton(),
        actions: [IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _cargar)],
        bottom: TabBar(
          controller: _tab,
          indicatorColor: const Color(0xFFE67E22),
          labelStyle: GoogleFonts.inter(fontWeight: FontWeight.w600, fontSize: 13),
          unselectedLabelStyle: GoogleFonts.inter(fontSize: 13),
          tabs: [
            const Tab(text: 'Stock'),
            Tab(text: _alertas.isEmpty ? 'Alertas' : 'Alertas  (${_alertas.length})'),
            const Tab(text: 'Movimientos'),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _registrarMovimiento,
        icon: const Icon(Icons.swap_horiz_rounded),
        label: Text('Movimiento', style: GoogleFonts.inter(fontWeight: FontWeight.w600)),
        backgroundColor: const Color(0xFFE67E22),
      ),
      body: _loading
          ? const SkeletonList(count: 5, tileHeight: 70)
          : _error != null
              ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.cloud_off_rounded, size: 56, color: Color(0xFF8A8AA0)),
                  const SizedBox(height: 16),
                  Text(_error!, style: GoogleFonts.inter(color: const Color(0xFF8A8AA0))),
                  const SizedBox(height: 16),
                  ElevatedButton(onPressed: _cargar, child: const Text('Reintentar')),
                ]))
              : TabBarView(
                  controller: _tab,
                  children: [
                    _buildStock(),
                    _buildAlertas(),
                    _buildMovimientos(),
                  ],
                ),
    );
  }

  Widget _buildStock() {
    if (_inventario.isEmpty) return _empty('Sin registros de inventario', Icons.warehouse_rounded);
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      itemCount: _inventario.length,
      itemBuilder: (ctx, i) {
        final item  = _inventario[i];
        final stock = (item['cantidadActual'] as num?)?.toInt() ?? 0;
        final color = stock <= 5
            ? const Color(0xFFE74C3C)
            : stock <= 20
                ? const Color(0xFFE67E22)
                : const Color(0xFF2ECC71);
        final nombre = _nombreProducto(item['productoId']?.toString());
        return _itemCard(
          icon: Icons.warehouse_rounded,
          iconColor: const Color(0xFFE67E22),
          title: nombre,
          subtitle: stock <= 5
              ? '⚠️ Stock crítico: $stock unidades'
              : stock <= 20
                  ? 'Stock bajo: $stock unidades'
                  : 'Stock disponible: $stock unidades',
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20)),
            child: Text('$stock',
                style: GoogleFonts.inter(
                    fontSize: 15, fontWeight: FontWeight.w800, color: color)),
          ),
        );
      },
    );
  }

  Widget _buildAlertas() {
    if (_alertas.isEmpty) {
      return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.check_circle_rounded, size: 56, color: Color(0xFF2ECC71)),
        const SizedBox(height: 16),
        Text('Sin alertas de stock', style: GoogleFonts.inter(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text('Todo el stock está en niveles seguros', style: GoogleFonts.inter(color: const Color(0xFF8A8AA0))),
      ]));
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      itemCount: _alertas.length,
      itemBuilder: (ctx, i) {
        final a      = _alertas[i];
        final nombre = _nombreProducto(a['productoId']?.toString());
        final stock  = (a['cantidadActual'] as num?)?.toInt() ?? 0;
        return _itemCard(
          icon: Icons.warning_amber_rounded,
          iconColor: const Color(0xFFE74C3C),
          title: nombre,
          subtitle: 'Stock crítico: $stock unidades — reponer pronto',
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
                color: const Color(0xFFE74C3C).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12)),
            child: Text('$stock',
                style: GoogleFonts.inter(
                    fontSize: 14, fontWeight: FontWeight.w800, color: const Color(0xFFE74C3C))),
          ),
        );
      },
    );
  }

  Widget _buildMovimientos() {
    if (_movimientos.isEmpty) return _empty('Sin movimientos registrados', Icons.swap_horiz_rounded);
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      itemCount: _movimientos.length,
      itemBuilder: (ctx, i) {
        final m         = _movimientos[i];
        final esEntrada = (m['tipo'] ?? '').toString().toLowerCase() == 'entrada';
        final color     = esEntrada ? const Color(0xFF2ECC71) : const Color(0xFFE74C3C);
        final nombre    = _nombreProducto(m['productoId']?.toString());
        return _itemCard(
          icon: esEntrada ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
          iconColor: color,
          title: nombre,
          subtitle: '${esEntrada ? "Entrada" : "Salida"} · ${m['cantidad'] ?? 0} unidades',
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8)),
            child: Text(
              esEntrada ? '+${m['cantidad']}' : '-${m['cantidad']}',
              style: GoogleFonts.inter(
                  fontSize: 13, fontWeight: FontWeight.w800, color: color),
            ),
          ),
        );
      },
    );
  }

  Widget _itemCard({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    Widget? trailing,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E2E),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: iconColor.withValues(alpha: 0.15)),
      ),
      child: Row(children: [
        Container(
          width: 38, height: 38,
          decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10)),
          child: Icon(icon, color: iconColor, size: 18),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.white)),
          Text(subtitle,
              style: GoogleFonts.inter(fontSize: 12, color: const Color(0xFF8A8AA0))),
        ])),
        if (trailing != null) ...[const SizedBox(width: 8), trailing],
      ]),
    );
  }

  Widget _empty(String msg, IconData icon) => Center(
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 56, color: const Color(0xFF8A8AA0)),
      const SizedBox(height: 16),
      Text(msg, style: GoogleFonts.inter(color: const Color(0xFF8A8AA0))),
    ]),
  );
}
