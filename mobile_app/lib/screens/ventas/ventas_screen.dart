import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../../models/venta.dart';
import '../../models/producto.dart';
import '../../models/cliente.dart';
import '../../services/ventas_service.dart';
import '../../services/productos_service.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/skeleton_card.dart';
import '../../services/clientes_service.dart';

class VentasScreen extends StatefulWidget {
  const VentasScreen({super.key});

  @override
  State<VentasScreen> createState() => _VentasScreenState();
}

class _VentasScreenState extends State<VentasScreen> {
  final _ventasService   = VentasService();
  final _productosService = ProductosService();
  final _clientesService  = ClientesService();

  List<Venta>    _ventas    = [];
  List<Producto> _productos = [];
  List<Cliente>  _clientes  = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() { _loading = true; _error = null; });
    try {
      final results = await Future.wait([
        _ventasService.listar(),
        _productosService.listar(),
        _clientesService.listar(),
      ]);
      setState(() {
        _ventas    = results[0] as List<Venta>;
        _productos = results[1] as List<Producto>;
        _clientes  = results[2] as List<Cliente>;
        _loading   = false;
      });
    } catch (e) {
      setState(() { _error = e.toString(); _loading = false; });
    }
  }

  String _nombreProducto(String id) {
    try {
      return _productos.firstWhere((p) => p.id == id).nombre;
    } catch (_) {
      return id.length > 8 ? '${id.substring(0, 8)}…' : id;
    }
  }

  String _nombreCliente(String? id) {
    if (id == null || id.isEmpty) return 'Sin cliente';
    try {
      final c = _clientes.firstWhere((c) => c.id == id);
      return '${c.nombre} ${c.apellido}'.trim();
    } catch (_) {
      return id.length > 8 ? '${id.substring(0, 8)}…' : id;
    }
  }

  Future<void> _nuevaVenta() async {
    Producto? productoSel;
    Cliente?  clienteSel;
    final cantidadCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: const Color(0xFF1E1E2E),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Nueva Venta',
              style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w700)),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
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
                  child: Text('${p.nombre}  ·  Bs ${p.precio.toStringAsFixed(2)}',
                      style: GoogleFonts.inter(color: Colors.white, fontSize: 13)),
                )).toList(),
                onChanged: (v) => setS(() => productoSel = v),
              ),
              const SizedBox(height: 12),
              // Dropdown clientes
              DropdownButtonFormField<Cliente?>(
                value: clienteSel,
                dropdownColor: const Color(0xFF2A2A3E),
                decoration: InputDecoration(
                  labelText: 'Cliente (opcional)',
                  labelStyle: GoogleFonts.inter(color: const Color(0xFF8A8AA0)),
                ),
                items: [
                  DropdownMenuItem<Cliente?>(
                    value: null,
                    child: Text('Sin cliente', style: GoogleFonts.inter(color: const Color(0xFF8A8AA0), fontSize: 13)),
                  ),
                  ..._clientes.map((c) => DropdownMenuItem(
                    value: c,
                    child: Text('${c.nombre} ${c.apellido}'.trim(),
                        style: GoogleFonts.inter(color: Colors.white, fontSize: 13)),
                  )),
                ],
                onChanged: (v) => setS(() => clienteSel = v),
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
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            ElevatedButton(
              onPressed: productoSel == null ? null : () async {
                final cantidad = int.tryParse(cantidadCtrl.text.trim()) ?? 0;
                if (cantidad <= 0) return;
                try {
                  await _ventasService.crear({
                    'productoId': productoSel!.id,
                    if (clienteSel != null) 'clienteId': clienteSel!.id,
                    'cantidad': cantidad,
                    'precioUnitario': productoSel!.precio,
                    'total': cantidad * productoSel!.precio,
                    'moneda': 'Bs',
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  _cargar();
                  if (mounted) AppSnackbar.exito(context, 'Venta registrada');
                } catch (e) {
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) AppSnackbar.error(context, e.toString());
                }
              },
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE74C3C)),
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
        title: const Text('Ventas'),
        leading: const BackButton(),
        actions: [IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _cargar)],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _nuevaVenta,
        icon: const Icon(Icons.point_of_sale_rounded),
        label: Text('Nueva', style: GoogleFonts.inter(fontWeight: FontWeight.w600)),
        backgroundColor: const Color(0xFFE74C3C),
      ),
      body: _loading
          ? const SkeletonList(count: 5, tileHeight: 130)
          : _error != null
              ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.cloud_off_rounded, size: 56, color: Color(0xFF8A8AA0)),
                  const SizedBox(height: 16),
                  Text(_error!, style: GoogleFonts.inter(color: const Color(0xFF8A8AA0)), textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  ElevatedButton(onPressed: _cargar, child: const Text('Reintentar')),
                ]))
              : _ventas.isEmpty
                  ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.point_of_sale_rounded, size: 56, color: Color(0xFF8A8AA0)),
                      const SizedBox(height: 16),
                      Text('Sin ventas registradas',
                          style: GoogleFonts.inter(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
                    ]))
                  : RefreshIndicator(
                      onRefresh: _cargar,
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
                        itemCount: _ventas.length,
                        itemBuilder: (ctx, i) {
                          final v = _ventas[i];
                          final estadoColor = v.estado == 'completada'
                              ? const Color(0xFF2ECC71)
                              : const Color(0xFFE74C3C);
                          return Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E1E2E),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: const Color(0xFFE74C3C).withValues(alpha: 0.15)),
                            ),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Container(
                                  width: 40, height: 40,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFE74C3C).withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(10)),
                                  child: const Icon(Icons.point_of_sale_rounded,
                                      color: Color(0xFFE74C3C), size: 20),
                                ),
                                const SizedBox(width: 12),
                                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(_nombreProducto(v.productoId),
                                      style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white),
                                      maxLines: 1, overflow: TextOverflow.ellipsis),
                                  Row(children: [
                                    const Icon(Icons.person_outline_rounded, size: 12, color: Color(0xFF8A8AA0)),
                                    const SizedBox(width: 3),
                                    Flexible(child: Text(_nombreCliente(v.clienteId),
                                        style: GoogleFonts.inter(fontSize: 12, color: const Color(0xFF8A8AA0)),
                                        overflow: TextOverflow.ellipsis)),
                                  ]),
                                ])),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: estadoColor.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(20)),
                                  child: Text(v.estadoLabel,
                                      style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: estadoColor)),
                                ),
                              ]),
                              const SizedBox(height: 12),
                              Row(children: [
                                _stat('${v.cantidad}', 'Cantidad', const Color(0xFF6C63FF)),
                                const SizedBox(width: 8),
                                _stat('Bs ${v.precioUnitario.toStringAsFixed(2)}', 'P. Unit', const Color(0xFF3498DB)),
                                const SizedBox(width: 8),
                                _stat('Bs ${v.total.toStringAsFixed(2)}', 'Total', const Color(0xFF2ECC71)),
                              ]),
                              if (v.estado == 'completada') ...[
                                const SizedBox(height: 10),
                                SizedBox(
                                  width: double.infinity,
                                  child: OutlinedButton.icon(
                                    onPressed: () async {
                                      await _ventasService.cancelar(v.id);
                                      _cargar();
                                    },
                                    icon: const Icon(Icons.cancel_rounded, size: 16),
                                    label: const Text('Cancelar venta'),
                                    style: OutlinedButton.styleFrom(
                                        foregroundColor: const Color(0xFFE74C3C),
                                        side: const BorderSide(color: Color(0xFFE74C3C))),
                                  ),
                                ),
                              ],
                            ]),
                          )
                              .animate()
                              .fadeIn(delay: (50 * i).ms, duration: 200.ms)
                              .slideY(begin: 0.1, end: 0);
                        },
                      ),
                    ),
    );
  }

  Widget _stat(String val, String label, Color color) => Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(val, style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: color)),
        Text(label, style: GoogleFonts.inter(fontSize: 10, color: const Color(0xFF8A8AA0))),
      ]),
    ),
  );
}
