import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../../models/compra.dart';
import '../../models/producto.dart';
import '../../services/compras_service.dart';
import '../../services/productos_service.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/skeleton_card.dart';

class ComprasScreen extends StatefulWidget {
  const ComprasScreen({super.key});

  @override
  State<ComprasScreen> createState() => _ComprasScreenState();
}

class _ComprasScreenState extends State<ComprasScreen> {
  final _comprasService   = ComprasService();
  final _productosService = ProductosService();

  List<Compra>   _compras   = [];
  List<Producto> _productos = [];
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
        _comprasService.listar(),
        _productosService.listar(),
      ]);
      setState(() {
        _compras   = results[0] as List<Compra>;
        _productos = results[1] as List<Producto>;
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

  Future<void> _nuevaCompra() async {
    Producto? productoSel;
    final proveedorCtrl = TextEditingController();
    final cantidadCtrl  = TextEditingController();
    final precioCtrl    = TextEditingController();

    await showDialog(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: const Color(0xFF1E1E2E),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Nueva Orden de Compra',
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
                onChanged: (v) => setS(() {
                  productoSel = v;
                  if (v != null) precioCtrl.text = v.precio.toStringAsFixed(2);
                }),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: proveedorCtrl,
                style: GoogleFonts.inter(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'Proveedor (opcional)',
                  labelStyle: GoogleFonts.inter(color: const Color(0xFF8A8AA0)),
                ),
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
              const SizedBox(height: 12),
              TextField(
                controller: precioCtrl,
                keyboardType: TextInputType.number,
                style: GoogleFonts.inter(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'Precio unitario (Bs)',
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
                final precio   = double.tryParse(precioCtrl.text.trim()) ?? 0;
                if (cantidad <= 0) return;
                try {
                  await _comprasService.crear({
                    'productoId': productoSel!.id,
                    'cantidad': cantidad,
                    'precioUnitario': precio,
                    'total': cantidad * precio,
                    'moneda': 'Bs',
                    if (proveedorCtrl.text.trim().isNotEmpty)
                      'proveedor': proveedorCtrl.text.trim(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  _cargar();
                  if (mounted) AppSnackbar.exito(context, 'Orden de compra creada');
                } catch (e) {
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) AppSnackbar.error(context, e.toString());
                }
              },
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF9B59B6)),
              child: const Text('Crear Orden'),
            ),
          ],
        ),
      ),
    );
  }

  Color _estadoColor(String estado) => switch (estado) {
    'recibido'  => const Color(0xFF2ECC71),
    'cancelado' => const Color(0xFFE74C3C),
    _           => const Color(0xFFF39C12),
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Compras'),
        leading: const BackButton(),
        actions: [IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _cargar)],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _nuevaCompra,
        icon: const Icon(Icons.shopping_cart_rounded),
        label: Text('Nueva Orden', style: GoogleFonts.inter(fontWeight: FontWeight.w600)),
        backgroundColor: const Color(0xFF9B59B6),
      ),
      body: _loading
          ? const SkeletonList(count: 5, tileHeight: 110)
          : _error != null
              ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.cloud_off_rounded, size: 56, color: Color(0xFF8A8AA0)),
                  const SizedBox(height: 16),
                  Text(_error!, style: GoogleFonts.inter(color: const Color(0xFF8A8AA0)), textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  ElevatedButton(onPressed: _cargar, child: const Text('Reintentar')),
                ]))
              : _compras.isEmpty
                  ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.shopping_cart_rounded, size: 56, color: Color(0xFF8A8AA0)),
                      const SizedBox(height: 16),
                      Text('Sin órdenes de compra',
                          style: GoogleFonts.inter(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Text('Toca + para crear una orden',
                          style: GoogleFonts.inter(color: const Color(0xFF8A8AA0))),
                    ]))
                  : RefreshIndicator(
                      onRefresh: _cargar,
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
                        itemCount: _compras.length,
                        itemBuilder: (ctx, i) {
                          final c = _compras[i];
                          final color = _estadoColor(c.estado);
                          return Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E1E2E),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: const Color(0xFF9B59B6).withValues(alpha: 0.15)),
                            ),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Container(
                                  width: 40, height: 40,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF9B59B6).withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(10)),
                                  child: const Icon(Icons.shopping_cart_rounded,
                                      color: Color(0xFF9B59B6), size: 20),
                                ),
                                const SizedBox(width: 12),
                                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(_nombreProducto(c.productoId),
                                      style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white),
                                      maxLines: 1, overflow: TextOverflow.ellipsis),
                                  if (c.proveedor != null)
                                    Row(children: [
                                      const Icon(Icons.store_rounded, size: 12, color: Color(0xFF8A8AA0)),
                                      const SizedBox(width: 3),
                                      Flexible(child: Text(c.proveedor!,
                                          style: GoogleFonts.inter(fontSize: 12, color: const Color(0xFF8A8AA0)),
                                          overflow: TextOverflow.ellipsis)),
                                    ]),
                                ])),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: color.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(20)),
                                  child: Text(c.estadoLabel,
                                      style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: color)),
                                ),
                              ]),
                              const SizedBox(height: 12),
                              Row(children: [
                                _stat('${c.cantidad}', 'Cantidad', const Color(0xFF6C63FF)),
                                const SizedBox(width: 8),
                                _stat('Bs ${c.precioUnitario.toStringAsFixed(2)}', 'P. Unit', const Color(0xFF3498DB)),
                                const SizedBox(width: 8),
                                _stat('Bs ${c.total.toStringAsFixed(2)}', 'Total', const Color(0xFF2ECC71)),
                              ]),
                              if (c.estado == 'pendiente') ...[
                                const SizedBox(height: 10),
                                Row(children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: () async {
                                        await _comprasService.recibirCompra(c.id);
                                        _cargar();
                                      },
                                      icon: const Icon(Icons.check_circle_rounded, size: 16),
                                      label: const Text('Recibir'),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: const Color(0xFF2ECC71),
                                        side: const BorderSide(color: Color(0xFF2ECC71))),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: () async {
                                        await _comprasService.actualizarEstado(c.id, 'cancelado');
                                        _cargar();
                                      },
                                      icon: const Icon(Icons.cancel_rounded, size: 16),
                                      label: const Text('Cancelar'),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: const Color(0xFFE74C3C),
                                        side: const BorderSide(color: Color(0xFFE74C3C))),
                                    ),
                                  ),
                                ]),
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
