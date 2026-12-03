import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../providers/back_office_provider.dart';
import '../../providers/ble_connection_provider.dart';
import '../../scanner/poster_barcode_parser.dart';
import '../../scanner/scan_keyboard_capture.dart';
import '../../scanner/scan_release_controller.dart';
import '../../theme/app_theme.dart';
import '../../widgets/review_count_badge.dart';
import '../../widgets/scan_outcome_snack_bar.dart';
import 'fulfilled_log_screen.dart';
import 'live_queue_screen.dart';
import 'review_list_screen.dart';

/// Back Office Home Screen
/// Provides bottom navigation between Live Queue and Fulfilled Log tabs
///
/// Navigation Structure:
/// - Tab 1: Live Queue (active screen for processing pending requests)
/// - Tab 2: Fulfilled Log (view completed requests)
///
/// Scanning: owns the [ScanReleaseController] (provided to both tabs) and a
/// [ScanKeyboardCapture] registered with [HardwareKeyboard] while this screen is
/// mounted. The capture observes keys and never consumes them, so scans arrive
/// whatever has focus. The app bar shows the needs-review count.

class BackOfficeHome extends StatefulWidget {
  const BackOfficeHome({super.key});

  @override
  State<BackOfficeHome> createState() => _BackOfficeHomeState();
}

class _BackOfficeHomeState extends State<BackOfficeHome> {
  int _currentIndex = 0;

  late final ScanReleaseController _scanController;
  late final ScanKeyboardCapture _capture;

  @override
  void initState() {
    super.initState();
    _scanController = ScanReleaseController(context.read<BackOfficeProvider>());
    _scanController.onTimeout = _showOutcome;
    _capture = ScanKeyboardCapture(onScan: _handleScan);
    HardwareKeyboard.instance.addHandler(_capture.handleKeyEvent);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_capture.handleKeyEvent);
    _capture.dispose();
    _scanController.dispose();
    super.dispose();
  }

  /// A badge and a poster typed in one stream arrive as one scan; they are
  /// split at the poster line and handled in order (badge, then poster).
  Future<void> _handleScan(String scan) async {
    for (final String part in PosterBarcodeParser.splitAtPosterLines(scan)) {
      if (!mounted) return;
      final ScanOutcome outcome = await _scanController.onScan(part);
      _showOutcome(outcome);
    }
  }

  void _showOutcome(ScanOutcome outcome) {
    if (!mounted) return;
    showScanOutcomeSnackBar(context, outcome);
  }

  void _openReviewList() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (BuildContext context) => const ReviewListScreen()));
  }

  // Screen list
  final List<Widget> _screens = [const LiveQueueScreen(), const FulfilledLogScreen()];

  void _onTabTapped(int index) {
    setState(() {
      _currentIndex = index;
    });
  }

  /// Get Bluetooth icon based on connection status
  IconData _getBluetoothIcon(BleConnectionStatus status) {
    switch (status) {
      case BleConnectionStatus.disconnected:
        return Icons.bluetooth_disabled;
      case BleConnectionStatus.scanning:
        return Icons.bluetooth_searching;
      case BleConnectionStatus.connecting:
        return Icons.bluetooth_searching;
      case BleConnectionStatus.connected:
        return Icons.bluetooth_connected;
      case BleConnectionStatus.error:
        return Icons.bluetooth_disabled;
    }
  }

  /// Get color for Bluetooth icon based on connection status
  Color _getBluetoothIconColor(BuildContext context, BleConnectionStatus status) {
    final colorScheme = Theme.of(context).colorScheme;
    switch (status) {
      case BleConnectionStatus.disconnected:
        return colorScheme.neutral;
      case BleConnectionStatus.scanning:
        return colorScheme.warning;
      case BleConnectionStatus.connecting:
        return colorScheme.warning;
      case BleConnectionStatus.connected:
        return colorScheme.success;
      case BleConnectionStatus.error:
        return colorScheme.error;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<ScanReleaseController>.value(
      value: _scanController,
      child: _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return Consumer<BleConnectionProvider>(
      builder: (context, bleConnectionProvider, child) {
        final status = bleConnectionProvider.status;
        final statusText = bleConnectionProvider.statusText;

        return Scaffold(
          appBar: AppBar(
            title: const Text('Back Office'),
            actions: [
              Selector<BackOfficeProvider, int>(
                selector: (BuildContext context, BackOfficeProvider p) => p.reviewCount,
                builder: (BuildContext context, int count, Widget? child) => ReviewCountBadge(
                  key: const Key('review-count-badge'),
                  count: count,
                  onPressed: _openReviewList,
                ),
              ),
              IconButton(
                icon: Icon(_getBluetoothIcon(status)),
                color: _getBluetoothIconColor(context, status),
                tooltip: 'BLE Status: $statusText',
                onPressed: () {
                  // TODO: Open BLE connection settings/diagnostics
                },
              ),
            ],
          ),
          body: IndexedStack(index: _currentIndex, children: _screens),
          bottomNavigationBar: BottomNavigationBar(
            currentIndex: _currentIndex,
            onTap: _onTabTapped,
            items: const [
              BottomNavigationBarItem(
                icon: Icon(Icons.playlist_play, size: 28),
                label: 'Queue',
                tooltip: 'Active Queue',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.check_circle, size: 28),
                label: 'Delivered',
                tooltip: 'Fulfilled Log',
              ),
            ],
            // Colors are now defined in theme - no need to override
            showUnselectedLabels: true,
            type: BottomNavigationBarType.fixed,
            elevation: 8,
          ),
        );
      },
    );
  }
}
