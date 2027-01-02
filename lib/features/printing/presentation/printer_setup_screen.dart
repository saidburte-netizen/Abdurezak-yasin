import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_thermal_printer/flutter_thermal_printer.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/snackbar.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../sales/data/sale_catalog_repository.dart';
import '../../settings/data/settings_repository.dart';
import '../data/printer_settings_repository.dart';
import '../data/printing_service.dart';
import '../domain/printer_settings.dart';

/// Printer setup: choose a system printer / PDF or an ESC/POS thermal
/// printer (network, USB or Bluetooth), pick the paper width and test print.
class PrinterSetupScreen extends ConsumerStatefulWidget {
  const PrinterSetupScreen({super.key});

  @override
  ConsumerState<PrinterSetupScreen> createState() => _PrinterSetupScreenState();
}

class _PrinterSetupScreenState extends ConsumerState<PrinterSetupScreen> {
  PrinterKind _kind = PrinterKind.system;
  int _width = 80;
  ThermalConnection _connection = ThermalConnection.network;
  String _printerName = '';
  String _printerAddress = '';
  final _portController = TextEditingController(text: '9100');
  final _hostController = TextEditingController();
  bool _scanning = false;
  bool _busy = false;
  bool _loaded = false;
  List<Printer> _found = const [];
  StreamSubscription<List<Printer>>? _devicesSub;

  @override
  void dispose() {
    _devicesSub?.cancel();
    _portController.dispose();
    _hostController.dispose();
    super.dispose();
  }

  void _apply(PrinterSettings s) {
    setState(() {
      _kind = s.kind;
      _width = s.paperWidthMm;
      _connection = s.connection;
      _printerName = s.printerName;
      _printerAddress = s.printerAddress;
      _portController.text = '${s.printerPort}';
      _hostController.text = s.connection == ThermalConnection.network
          ? s.printerAddress
          : '';
      _loaded = true;
    });
  }

  PrinterSettings _current() {
    final port = int.tryParse(_portController.text.trim()) ?? 9100;
    return PrinterSettings(
      kind: _kind,
      paperWidthMm: _width,
      connection: _connection,
      printerName: _printerName.trim(),
      printerAddress: _printerAddress.trim(),
      printerPort: (port < 1 || port > 65535) ? 9100 : port,
    );
  }

  Future<void> _save({bool quiet = false}) async {
    final settings = _current();
    if (settings.kind == PrinterKind.thermal) {
      if (!settings.hasThermalPrinter) {
        showAppSnackBar(
          context,
          _connection == ThermalConnection.network
              ? 'Enter the printer IP address, then tap "Use this address".'
              : 'Scan and choose a printer first.',
          error: true,
        );
        return;
      }
    }
    await ref.read(printerSettingsProvider.notifier).save(settings);
    if (!quiet && mounted) {
      showAppSnackBar(context, 'Printer saved for this device.');
    }
  }

  Future<void> _scan() async {
    setState(() {
      _scanning = true;
      _found = const [];
    });
    final thermal = FlutterThermalPrinter.instance;
    await _devicesSub?.cancel();
    _devicesSub = thermal.devicesStream.listen((printers) {
      if (!mounted) return;
      setState(() => _found = printers);
    });
    try {
      await thermal.getPrinters(
        refreshDuration: const Duration(seconds: 4),
        connectionTypes: _connection == ThermalConnection.ble
            ? [ConnectionType.BLE]
            : [ConnectionType.USB],
      );
    } catch (error) {
      if (mounted) {
        showAppSnackBar(
          context,
          'Could not scan for printers. Check Bluetooth or the USB cable, '
          'and allow the permission if asked.',
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  void _useNetwork() {
    final host = _hostController.text.trim();
    if (host.isEmpty) {
      showAppSnackBar(context, 'Enter the printer IP address.', error: true);
      return;
    }
    setState(() {
      _printerAddress = host;
      _printerName = 'Network printer $host';
    });
    showAppSnackBar(context, 'Network printer address set. Tap Save.');
  }

  Future<void> _testPrint() async {
    final settings = _current();
    if (settings.kind == PrinterKind.thermal && !settings.hasThermalPrinter) {
      showAppSnackBar(context, 'Choose a printer first.', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await _save(quiet: true);
      final shopSettings = await ref.read(settingsRepositoryProvider).fetch();
      String cashierName = 'Test';
      var shop = ref.read(saleCatalogProvider).value?.shop;
      final profile = ref.read(currentProfileProvider);
      if (profile != null) {
        cashierName = profile.fullName;
        if (shop == null && profile.shopId != null) {
          try {
            final catalog = await ref
                .read(saleCatalogRepositoryProvider)
                .load(
                  shopId: profile.shopId!,
                  shopName: profile.shopName ?? '',
                );
            shop = catalog.shop;
          } catch (_) {
            shop = null;
          }
        }
      }
      if (!mounted) return;
      await ref
          .read(printingServiceProvider)
          .testPrint(
            context: context,
            settings: settings,
            shopSettings: shopSettings,
            shop: shop,
            cashierName: cashierName,
          );
      if (!mounted) return;
      showAppSnackBar(context, 'Test receipt sent to the printer.');
    } on PrintFailure catch (failure) {
      if (!mounted) return;
      showAppSnackBar(context, failure.message, error: true);
    } catch (error) {
      if (!mounted) return;
      showAppSnackBar(context, mapError(error).message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<PrinterSettings>>(printerSettingsProvider, (_, next) {
      final value = next.value;
      if (value != null && !_loaded) _apply(value);
    });
    final saved = ref.watch(printerSettingsProvider).value;
    if (!_loaded && saved != null) _apply(saved);

    final theme = Theme.of(context);
    final profile = ref.watch(currentProfileProvider);
    final home = profile?.isAdmin == true
        ? '/admin'
        : profile?.isSalesPerson == true
        ? '/sales'
        : '/cashier';
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(
          onPressed: () {
            final navigator = Navigator.of(context);
            if (navigator.canPop()) {
              navigator.pop();
            } else {
              context.go(home);
            }
          },
        ),
        title: const Text('Printer setup'),
      ),
      backgroundColor: AppColors.surfaceTint,
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'How do you print receipts?',
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 12),
                              _ChoiceTile(
                                selected: _kind == PrinterKind.system,
                                icon: Icons.print_outlined,
                                title: 'System printer or PDF',
                                subtitle:
                                    'Uses the normal print dialog on this '
                                    'device. Choose a printer, or save the '
                                    'receipt as a PDF file.',
                                onTap: () =>
                                    setState(() => _kind = PrinterKind.system),
                              ),
                              const SizedBox(height: 10),
                              _ChoiceTile(
                                selected: _kind == PrinterKind.thermal,
                                icon: Icons.receipt_long_outlined,
                                title: 'Thermal receipt printer (ESC/POS)',
                                subtitle:
                                    'For 58 mm or 80 mm receipt printers. '
                                    'Works over network (Wi-Fi), USB or '
                                    'Bluetooth.',
                                onTap: () =>
                                    setState(() => _kind = PrinterKind.thermal),
                              ),
                              const SizedBox(height: 20),
                              Text(
                                'Paper width',
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 10,
                                children: [
                                  ChoiceChip(
                                    label: const Text('58 mm'),
                                    selected: _width == 58,
                                    onSelected: (_) =>
                                        setState(() => _width = 58),
                                  ),
                                  ChoiceChip(
                                    label: const Text('80 mm'),
                                    selected: _width == 80,
                                    onSelected: (_) =>
                                        setState(() => _width = 80),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_kind == PrinterKind.thermal) ...[
                        const SizedBox(height: 16),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Thermal printer connection',
                                  style: theme.textTheme.titleMedium,
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 10,
                                  children: [
                                    ChoiceChip(
                                      label: const Text('Network (Wi-Fi)'),
                                      selected:
                                          _connection ==
                                          ThermalConnection.network,
                                      onSelected: (_) => setState(() {
                                        _connection = ThermalConnection.network;
                                        _found = const [];
                                      }),
                                    ),
                                    ChoiceChip(
                                      label: const Text('USB'),
                                      selected:
                                          _connection == ThermalConnection.usb,
                                      onSelected: (_) => setState(() {
                                        _connection = ThermalConnection.usb;
                                        _found = const [];
                                      }),
                                    ),
                                    ChoiceChip(
                                      label: const Text('Bluetooth'),
                                      selected:
                                          _connection == ThermalConnection.ble,
                                      onSelected: (_) => setState(() {
                                        _connection = ThermalConnection.ble;
                                        _found = const [];
                                      }),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                if (_connection == ThermalConnection.network)
                                  ..._networkSection(theme)
                                else
                                  ..._scanSection(theme),
                                const SizedBox(height: 12),
                                if (_printerName.isNotEmpty)
                                  Text(
                                    'Chosen printer: $_printerName '
                                    '($_printerAddress)',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          FilledButton.icon(
                            onPressed: _busy ? null : _testPrint,
                            icon: const Icon(Icons.print),
                            label: Text(
                              _busy ? 'Printing...' : 'Save and test print',
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : () => _save(),
                            icon: const Icon(Icons.save_outlined),
                            label: const Text('Save'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'A printing problem never loses a sale. The receipt '
                        'stays in Receipts, and you can print it again.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.textMuted,
                        ),
                      ),
                      if (_kind == PrinterKind.thermal &&
                          _connection != ThermalConnection.network) ...[
                        const SizedBox(height: 8),
                        Text(
                          'On Windows, USB thermal printers use the printer '
                          'driver installed in Windows. On Android, allow '
                          'Bluetooth or USB access when the system asks.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  List<Widget> _networkSection(ThemeData theme) => [
    Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: TextField(
            controller: _hostController,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Printer IP address',
              hintText: '192.168.1.50',
              isDense: true,
            ),
            onSubmitted: (_) => _useNetwork(),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 110,
          child: TextField(
            controller: _portController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Port', isDense: true),
          ),
        ),
        const SizedBox(width: 10),
        OutlinedButton(onPressed: _useNetwork, child: const Text('Use')),
      ],
    ),
    const SizedBox(height: 8),
    Text(
      'Most receipt printers use port 9100. Keep the printer and this device '
      'on the same Wi-Fi network.',
      style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
    ),
  ];

  List<Widget> _scanSection(ThemeData theme) => [
    OutlinedButton.icon(
      onPressed: _scanning ? null : _scan,
      icon: _scanning
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.search),
      label: Text(_scanning ? 'Scanning...' : 'Scan for printers'),
    ),
    const SizedBox(height: 10),
    if (_found.isEmpty)
      Text(
        'No printers found yet. Turn the printer on, then tap Scan.',
        style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
      )
    else
      ..._found.map(
        (p) => ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            p.connectionType == ConnectionType.BLE
                ? Icons.bluetooth
                : Icons.usb,
          ),
          title: Text(p.name ?? 'Printer'),
          subtitle: Text('${p.connectionTypeString}  ${p.address ?? ''}'),
          trailing:
              _printerAddress.isNotEmpty && _printerAddress == (p.address ?? '')
              ? const Icon(Icons.check_circle, color: AppColors.success)
              : const Icon(Icons.chevron_right),
          onTap: () => setState(() {
            _printerName = p.name ?? 'Printer';
            _printerAddress = p.address ?? '';
          }),
        ),
      ),
  ];
}

class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: selected ? const Color(0xFFEAF2FD) : Colors.white,
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              color: selected ? AppColors.primary : AppColors.textMuted,
            ),
            const SizedBox(width: 12),
            Icon(icon, color: AppColors.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
