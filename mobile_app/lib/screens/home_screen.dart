import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:intl/intl.dart';
import '../models/venta.dart';
import '../models/compra.dart';
import '../models/producto.dart';
import '../services/clientes_service.dart';
import '../services/productos_service.dart';
import '../services/ventas_service.dart';
import '../services/compras_service.dart';
import 'productos/productos_screen.dart';
import 'clientes/clientes_screen.dart';
import 'inventario/inventario_screen.dart';
import 'compras/compras_screen.dart';
import 'ventas/ventas_screen.dart';
import 'ia/ia_chat_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int?    _totalClientes;
  int?    _totalProductos;
  int?    _totalVentas;
  int?    _totalCompras;
  double  _ventasBs   = 0;
  double  _comprasBs  = 0;
  int     _alertasStock = 0;
  DateTime? _ultimaActualizacion;
  bool _loadingStats = true;

  @override
  void initState() {
    super.initState();
    _cargarStats();
  }

  Future<void> _cargarStats() async {
    setState(() => _loadingStats = true);
    try {
      final results = await Future.wait([
        ClientesService().listar().then<int>((l) => l.length).catchError((_) => 0),
        ProductosService().listar().catchError((_) => <Producto>[]),
        VentasService().listar().catchError((_) => <Venta>[]),
        ComprasService().listar().catchError((_) => <Compra>[]),
      ]);

      final productos = results[1] as List<Producto>;
      final ventas    = results[2] as List<Venta>;
      final compras   = results[3] as List<Compra>;

      if (mounted) {
        setState(() {
          _totalClientes  = results[0] as int;
          _totalProductos = productos.length;
          _totalVentas    = ventas.length;
          _totalCompras   = compras.length;
          _ventasBs       = ventas.fold(0, (sum, v) => sum + v.total);
          _comprasBs      = compras.fold(0, (sum, c) => sum + c.total);
          _alertasStock   = productos.where((p) => p.stock <= 5).length;
          _ultimaActualizacion = DateTime.now();
          _loadingStats   = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingStats = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: RefreshIndicator(
        onRefresh: _cargarStats,
        child: CustomScrollView(
          slivers: [
            _buildAppBar(),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  _buildHeader(),
                  const SizedBox(height: 20),
                  _buildStatsRow(),
                  const SizedBox(height: 16),
                  _buildResumenFinanciero(),
                  if (_alertasStock > 0) ...[
                    const SizedBox(height: 12),
                    _buildAlertaStock(),
                  ],
                  const SizedBox(height: 24),
                  _buildIaBanner(),
                  const SizedBox(height: 24),
                  Text('MÓDULOS ERP',
                      style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w700,
                          color: const Color(0xFF8A8AA0), letterSpacing: 1.4)),
                  const SizedBox(height: 12),
                  _buildModulosGrid(),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  SliverAppBar _buildAppBar() {
    return SliverAppBar(
      expandedHeight: 0,
      floating: true,
      snap: true,
      backgroundColor: const Color(0xFF13131F),
      title: Row(children: [
        Container(
          width: 32, height: 32,
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [Color(0xFF6C63FF), Color(0xFF9B59B6)]),
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Icon(Icons.dashboard_rounded, size: 18, color: Colors.white),
        ),
        const SizedBox(width: 10),
        Text('ERP Serverless',
            style: GoogleFonts.inter(fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white)),
      ]),
      actions: [
        GestureDetector(
          onTap: _cargarStats,
          child: Container(
            margin: const EdgeInsets.only(right: 16),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFF1A3A2A),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFF2ECC71).withValues(alpha: 0.4)),
            ),
            child: Row(children: [
              Container(width: 6, height: 6,
                  decoration: const BoxDecoration(color: Color(0xFF2ECC71), shape: BoxShape.circle)),
              const SizedBox(width: 6),
              Text('AWS', style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: const Color(0xFF2ECC71))),
            ]),
          ),
        ),
      ],
    );
  }

  Widget _buildHeader() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Bienvenido 👋', style: GoogleFonts.inter(fontSize: 14, color: const Color(0xFF8A8AA0))),
            const SizedBox(height: 4),
            Text('Panel de Control',
                style: GoogleFonts.inter(fontSize: 28, fontWeight: FontWeight.w800, color: Colors.white, height: 1.1)),
          ]),
        ),
        if (_ultimaActualizacion != null)
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('Actualizado', style: GoogleFonts.inter(fontSize: 9, color: const Color(0xFF5A5A7A))),
            Text(
              DateFormat('HH:mm').format(_ultimaActualizacion!),
              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: const Color(0xFF8A8AA0)),
            ),
          ]),
      ],
    ).animate().fadeIn(duration: 400.ms).slideY(begin: -0.2, end: 0, duration: 400.ms);
  }

  Widget _buildStatsRow() {
    final stats = [
      (label: 'Clientes',  value: _totalClientes,  icon: Icons.people_alt_rounded,     color: const Color(0xFF2ECC71)),
      (label: 'Productos', value: _totalProductos,  icon: Icons.inventory_2_rounded,    color: const Color(0xFF3498DB)),
      (label: 'Ventas',    value: _totalVentas,     icon: Icons.point_of_sale_rounded,  color: const Color(0xFFE74C3C)),
      (label: 'Compras',   value: _totalCompras,    icon: Icons.shopping_cart_rounded,  color: const Color(0xFF9B59B6)),
    ];

    return Row(
      children: stats.asMap().entries.map((e) {
        final i = e.key;
        final s = e.value;
        return Expanded(
          child: Container(
            margin: EdgeInsets.only(left: i == 0 ? 0 : 8),
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF1E1E2E),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: s.color.withValues(alpha: 0.2)),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(s.icon, color: s.color, size: 18),
              const SizedBox(height: 6),
              _loadingStats
                  ? SizedBox(
                      width: 24, height: 14,
                      child: LinearProgressIndicator(
                        backgroundColor: s.color.withValues(alpha: 0.1),
                        color: s.color,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    )
                  : Text(
                      '${s.value ?? 0}',
                      style: GoogleFonts.inter(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
              const SizedBox(height: 2),
              Text(s.label, style: GoogleFonts.inter(fontSize: 9, color: const Color(0xFF8A8AA0)),
                  textAlign: TextAlign.center),
            ]),
          ).animate().fadeIn(delay: (80 * i).ms, duration: 300.ms).scaleXY(begin: 0.9, end: 1, duration: 300.ms),
        );
      }).toList(),
    );
  }

  Widget _buildResumenFinanciero() {
    final balance = _ventasBs - _comprasBs;
    final balancePositivo = balance >= 0;
    final fmt = NumberFormat('#,##0.00', 'es_BO');

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E2E),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF6C63FF).withValues(alpha: 0.15)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.bar_chart_rounded, color: Color(0xFF6C63FF), size: 16),
          const SizedBox(width: 8),
          Text('Resumen Financiero',
              style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white)),
          const Spacer(),
          if (_loadingStats)
            const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF6C63FF)))
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: (balancePositivo ? const Color(0xFF2ECC71) : const Color(0xFFE74C3C)).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(
                  balancePositivo ? Icons.trending_up_rounded : Icons.trending_down_rounded,
                  size: 12,
                  color: balancePositivo ? const Color(0xFF2ECC71) : const Color(0xFFE74C3C),
                ),
                const SizedBox(width: 4),
                Text(
                  '${balancePositivo ? "+" : ""}Bs ${fmt.format(balance)}',
                  style: GoogleFonts.inter(
                    fontSize: 10, fontWeight: FontWeight.w700,
                    color: balancePositivo ? const Color(0xFF2ECC71) : const Color(0xFFE74C3C),
                  ),
                ),
              ]),
            ),
        ]),
        const SizedBox(height: 16),
        Row(children: [
          // Ventas
          Expanded(
            child: _financialStat(
              icon: Icons.arrow_upward_rounded,
              label: 'Ingresos (Ventas)',
              amount: _loadingStats ? null : _ventasBs,
              color: const Color(0xFF2ECC71),
            ),
          ),
          const SizedBox(width: 12),
          // Compras
          Expanded(
            child: _financialStat(
              icon: Icons.arrow_downward_rounded,
              label: 'Gastos (Compras)',
              amount: _loadingStats ? null : _comprasBs,
              color: const Color(0xFFE74C3C),
            ),
          ),
        ]),
      ]),
    ).animate().fadeIn(delay: 150.ms, duration: 350.ms).slideY(begin: 0.1, end: 0, duration: 350.ms);
  }

  Widget _financialStat({
    required IconData icon,
    required String label,
    required double? amount,
    required Color color,
  }) {
    final fmt = NumberFormat('#,##0.00', 'es_BO');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 24, height: 24,
            decoration: BoxDecoration(color: color.withValues(alpha: 0.15), shape: BoxShape.circle),
            child: Icon(icon, color: color, size: 13),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(label,
                style: GoogleFonts.inter(fontSize: 9, color: const Color(0xFF8A8AA0)),
                overflow: TextOverflow.ellipsis),
          ),
        ]),
        const SizedBox(height: 8),
        amount == null
            ? Container(height: 16, width: 70,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(4)))
            : Text(
                'Bs ${fmt.format(amount)}',
                style: GoogleFonts.inter(
                    fontSize: 15, fontWeight: FontWeight.w800, color: color),
              ),
      ]),
    );
  }

  Widget _buildAlertaStock() {
    return GestureDetector(
      onTap: () => Navigator.push(context, _slide(const InventarioScreen())),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: const Color(0xFF2A0A0A),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFE74C3C).withValues(alpha: 0.45)),
        ),
        child: Row(children: [
          Container(
            width: 36, height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFE74C3C).withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.warning_amber_rounded, color: Color(0xFFE74C3C), size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              '$_alertasStock ${_alertasStock == 1 ? "producto" : "productos"} con stock crítico',
              style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: const Color(0xFFE74C3C)),
            ),
            Text('Stock ≤ 5 unidades · Toca para ver Inventario',
                style: GoogleFonts.inter(fontSize: 10, color: const Color(0xFF8A8AA0))),
          ])),
          const Icon(Icons.arrow_forward_ios_rounded, color: Color(0xFFE74C3C), size: 12),
        ]),
      ),
    ).animate().fadeIn(duration: 300.ms).shakeX(duration: 500.ms, hz: 3, amount: 2);
  }

  Widget _buildIaBanner() {
    return GestureDetector(
      onTap: () => Navigator.push(context, _slide(const IaChatScreen())),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
              colors: [Color(0xFF6C63FF), Color(0xFF9B3FBF)],
              begin: Alignment.topLeft, end: Alignment.bottomRight),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [BoxShadow(color: const Color(0xFF6C63FF).withValues(alpha: 0.35), blurRadius: 20, offset: const Offset(0, 8))],
        ),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              _chip('⚡ NLP Local'),
              const SizedBox(width: 6),
              _chip('Sin servidor'),
            ]),
            const SizedBox(height: 10),
            Text('Asistente IA\npara tu ERP',
                style: GoogleFonts.inter(fontSize: 22, fontWeight: FontWeight.w800, color: Colors.white, height: 1.2)),
            const SizedBox(height: 6),
            Text('Escribe en lenguaje natural — el Parser NLP ejecuta los endpoints automáticamente',
                style: GoogleFonts.inter(fontSize: 11, color: Colors.white.withValues(alpha: 0.8))),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
              child: Text('Abrir Asistente →',
                  style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: const Color(0xFF6C63FF))),
            ),
          ])),
          const SizedBox(width: 16),
          const Text('🤖', style: TextStyle(fontSize: 60)),
        ]),
      ),
    ).animate().fadeIn(delay: 200.ms, duration: 400.ms).slideY(begin: 0.15, end: 0, duration: 400.ms);
  }

  Widget _chip(String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.2),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(label, style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white)),
      );

  Widget _buildModulosGrid() {
    final modulos = [
      _ModuloItem(icon: Icons.people_alt_rounded,    label: 'Clientes',   desc: 'Gestión de clientes',  color: const Color(0xFF2ECC71), screen: const ClientesScreen()),
      _ModuloItem(icon: Icons.inventory_2_rounded,   label: 'Productos',  desc: 'CRUD completo',         color: const Color(0xFF3498DB), screen: const ProductosScreen()),
      _ModuloItem(icon: Icons.point_of_sale_rounded, label: 'Ventas',     desc: 'Registro de ventas',   color: const Color(0xFFE74C3C), screen: const VentasScreen()),
      _ModuloItem(icon: Icons.shopping_cart_rounded, label: 'Compras',    desc: 'Órdenes de compra',    color: const Color(0xFF9B59B6), screen: const ComprasScreen()),
      _ModuloItem(icon: Icons.warehouse_rounded,     label: 'Inventario', desc: 'Stock y alertas',      color: const Color(0xFFE67E22), screen: const InventarioScreen()),
    ];

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2, crossAxisSpacing: 12, mainAxisSpacing: 12, childAspectRatio: 1.15),
      itemCount: modulos.length,
      itemBuilder: (context, i) => _ModuloCard(item: modulos[i], onTap: () {
        Navigator.push(context, _slide(modulos[i].screen));
      }).animate().fadeIn(delay: (80 * i).ms, duration: 300.ms).slideY(begin: 0.2, end: 0, duration: 300.ms),
    );
  }

  PageRouteBuilder _slide(Widget page) => PageRouteBuilder(
        pageBuilder: (_, __, ___) => page,
        transitionsBuilder: (_, anim, __, child) => SlideTransition(
          position: Tween(begin: const Offset(1, 0), end: Offset.zero)
              .animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
          child: child,
        ),
        transitionDuration: const Duration(milliseconds: 280),
      );
}

class _ModuloItem {
  final IconData icon;
  final String label;
  final String desc;
  final Color color;
  final Widget screen;
  _ModuloItem({required this.icon, required this.label, required this.desc, required this.color, required this.screen});
}

class _ModuloCard extends StatelessWidget {
  final _ModuloItem item;
  final VoidCallback onTap;
  const _ModuloCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF1E1E2E),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: item.color.withValues(alpha: 0.25), width: 1.5),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 42, height: 42,
            decoration: BoxDecoration(
              color: item.color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(item.icon, color: item.color, size: 22),
          ),
          const Spacer(),
          Text(item.label,
              style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white)),
          const SizedBox(height: 2),
          Text(item.desc,
              style: GoogleFonts.inter(fontSize: 10, color: const Color(0xFF8A8AA0))),
          const SizedBox(height: 4),
          Row(children: [
            const Spacer(),
            Icon(Icons.arrow_forward_ios_rounded, color: item.color.withValues(alpha: 0.6), size: 11),
          ]),
        ]),
      ),
    );
  }
}
