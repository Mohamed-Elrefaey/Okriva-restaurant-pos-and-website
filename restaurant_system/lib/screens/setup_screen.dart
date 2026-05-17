import 'package:flutter/material.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:restaurant_system/services/initial_sync_service.dart';
import 'package:restaurant_system/services/background_sync_service.dart';

class SetupScreen extends StatefulWidget {
  final String restaurantSlug;
  final String token;

  const SetupScreen({
    super.key,
    required this.restaurantSlug,
    required this.token,
  });

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  bool _isSyncing = false;
  String? _error;
  double _progress = 0;
  String _status = 'جاري التحضير...';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _performInitialSetup();
    });
  }

  Future<void> _performInitialSetup() async {
    setState(() {
      _isSyncing = true;
      _status = 'جاري تحميل بيانات المطعم...';
      _progress = 0.1;
    });

    try {
      final connectivity = await Connectivity().checkConnectivity();
      final hasInternet = connectivity.contains(ConnectivityResult.mobile) ||
          connectivity.contains(ConnectivityResult.wifi) ||
          connectivity.contains(ConnectivityResult.ethernet);

      if (!hasInternet) {
        setState(() {
          _error = 'يلزم الاتصال بالإنترنت لأول مرة لتحميل بيانات المطعم';
          _isSyncing = false;
        });
        return;
      }

      setState(() {
        _status = 'جاري تحميل الأقسام والمنتجات...';
        _progress = 0.3;
      });

      final success = await InitialSyncService.syncAllData(
        widget.restaurantSlug,
        widget.token,
      );

      if (success && mounted) {
        setState(() {
          _status = 'تم التحميل بنجاح!';
          _progress = 1.0;
        });

        await OfflineDatabaseService.savePreference('setup_complete', 'true');

        BackgroundSyncService.startPeriodicSync();

        if (mounted) {
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
      } else if (mounted) {
        setState(() {
          _error = 'فشل تحميل البيانات، يرجى المحاولة مرة أخرى';
          _isSyncing = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isSyncing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Container(
          padding: const EdgeInsets.all(32),
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.cloud_download, size: 64, color: Colors.blue),
              const SizedBox(height: 24),
              const Text(
                'إعداد النظام للمرة الأولى',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 24),
              if (_error != null)
                Column(
                  children: [
                    Text(
                      _error!,
                      style: const TextStyle(color: Colors.red),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _performInitialSetup,
                      child: const Text('إعادة المحاولة'),
                    ),
                  ],
                )
              else if (_isSyncing)
                Column(
                  children: [
                    LinearProgressIndicator(value: _progress),
                    const SizedBox(height: 16),
                    Text(_status),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
