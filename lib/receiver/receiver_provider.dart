import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../local_server/local_http_server.dart';
import '../local_server/server_config.dart';
import '../local_server/web_assets.dart';
import '../security/session_manager.dart';
import '../settings/settings_provider.dart';
import '../shared/constants.dart';
import '../shared/network_utils.dart';
import '../shared/platform_bridge.dart';
import '../upload/upload_coordinator.dart';

enum ReceiverState { idle, starting, listening, error }

enum ReceiveConnectionMode { directHotspot, sameWifi }

class ReceiverProvider extends ChangeNotifier {
  ReceiverProvider({
    required this._httpServer,
    required this._sessionManager,
    required this._uploadCoordinator,
    required SettingsProvider settingsProvider,
  }) : _settings = settingsProvider;

  final LocalHttpServer _httpServer;
  final SessionManager _sessionManager;
  final UploadCoordinator _uploadCoordinator;
  final SettingsProvider _settings;

  ReceiverState _state = ReceiverState.idle;
  ReceiveConnectionMode _mode = ReceiveConnectionMode.directHotspot;
  DirectHotspotInfo? _hotspotInfo;
  String? _errorMessage;
  bool _localNetworkDenied = false;
  bool _notificationDenied = false;
  bool _isIgnoringBatteryOpt = true;
  bool _hotspotPermissionDenied = false;
  Timer? _countdownTimer;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  ReceiverState get state => _state;
  ReceiveConnectionMode get mode => _mode;
  DirectHotspotInfo? get hotspotInfo => _hotspotInfo;
  String? get errorMessage => _errorMessage;
  bool get localNetworkDenied => _localNetworkDenied;
  bool get notificationDenied => _notificationDenied;
  bool get isIgnoringBatteryOpt => _isIgnoringBatteryOpt;
  bool get hotspotPermissionDenied => _hotspotPermissionDenied;
  ReceiverSession? get session => _sessionManager.activeSession;
  bool get isListening => _state == ReceiverState.listening && session != null;

  void setMode(ReceiveConnectionMode nextMode) {
    if (_mode == nextMode || _state == ReceiverState.starting || isListening) {
      return;
    }
    _mode = nextMode;
    _errorMessage = null;
    if (_state == ReceiverState.error) {
      _state = ReceiverState.idle;
    }
    notifyListeners();
  }

  Future<void> refreshEnvironmentStatus() async {
    _isIgnoringBatteryOpt =
        await PlatformBridge.isIgnoringBatteryOptimizations();
    final lnStatus = await PlatformBridge.checkLocalNetworkPermission();
    _localNetworkDenied = lnStatus == 'denied';
    notifyListeners();
  }

  Future<void> startReceiving() async {
    if (_state == ReceiverState.starting || _state == ReceiverState.listening) {
      return;
    }

    _state = ReceiverState.starting;
    _errorMessage = null;
    _localNetworkDenied = false;
    _notificationDenied = false;
    _hotspotPermissionDenied = false;
    _hotspotInfo = null;
    notifyListeners();

    try {
      // 1. Request runtime notification permission on Android 13+ (non-fatal if denied)
      final sdkInt = await PlatformBridge.getSdkInt();
      if (sdkInt >= 33) {
        final notifStatus = await Permission.notification.request();
        _notificationDenied =
            notifStatus.isDenied || notifStatus.isPermanentlyDenied;
      }

      // 2. Android 16/17 Local Network Access permission
      final lnStatus = await PlatformBridge.requestLocalNetworkPermission();
      if (lnStatus == 'denied') {
        _localNetworkDenied = true;
        _state = ReceiverState.error;
        _errorMessage = 'Local Network permission was denied. NEXDROP needs Local Network access so other devices can reach this device.';
        notifyListeners();
        return;
      }

      // 3. Resolve local interface: Direct Local-Only Hotspot OR Same Wi-Fi / Portable Hotspot
      late final LocalInterfaceCandidate iface;
      if (_mode == ReceiveConnectionMode.directHotspot) {
        try {
          final hotspot = await PlatformBridge.startLocalHotspot();
          final parsedIp = InternetAddress.tryParse(hotspot.ip);
          if (parsedIp == null) {
            await PlatformBridge.stopLocalHotspot();
            _state = ReceiverState.error;
            _errorMessage =
                'Direct Hotspot started with an invalid IPv4 address (${hotspot.ip}).';
            notifyListeners();
            return;
          }
          _hotspotInfo = hotspot;
          iface = LocalInterfaceCandidate(
            address: parsedIp,
            interfaceName: hotspot.interfaceName,
            isWifiOrHotspot: true,
            isHotspot: true,
          );
        } on PlatformException catch (e) {
          if (e.code == 'HOTSPOT_PERMISSION_DENIED') {
            _hotspotPermissionDenied = true;
          }
          _state = ReceiverState.error;
          _errorMessage = e.message ?? 'Could not create Direct Wi-Fi Hotspot. Turn Wi-Fi ON or switch to Same Wi-Fi / Portable Hotspot mode.';
          notifyListeners();
          return;
        }
      } else {
        final found = await NetworkUtils.findLocalWifiOrHotspotInterface();
        if (found == null) {
          _state = ReceiverState.error;
          _errorMessage = 'No active Wi-Fi or Portable Hotspot IPv4 network found. Connect both devices to the same Wi-Fi, turn on Personal Hotspot, or switch to Direct Hotspot mode.';
          notifyListeners();
          return;
        }
        iface = found;
      }

      // 4. Load Safari web assets and start local HTTP server
      final assets = await WebAssetBundle.loadFromFlutterAssets();
      final config = LocalServerConfig(
        bindAddress: iface.address,
        interfaceName: iface.interfaceName,
        isHotspot: iface.isHotspot,
        deviceName: _settings.deviceName,
        maxFileSizeBytes: _settings.maxFileSizeBytes,
        maxFileCount: AppConstants.defaultMaxFileCount,
        sessionDuration: _settings.sessionDuration,
      );

      final createdSession = await _httpServer.start(
        config: config,
        assets: assets,
      );

      // 5. Start Android foreground service & optional wakelock
      await PlatformBridge.startForegroundService(
        title: 'NEXDROP Receiver Active',
        body: _hotspotInfo != null
            ? 'Direct Wi-Fi: ${_hotspotInfo!.ssid}'
            : 'Listening on ${createdSession.boundIp}:${createdSession.port}',
      );

      if (_settings.keepScreenOn) {
        try {
          await WakelockPlus.enable();
        } catch (_) {}
      }

      _isIgnoringBatteryOpt =
          await PlatformBridge.isIgnoringBatteryOptimizations();
      _startSessionWatchers();

      _state = ReceiverState.listening;
      notifyListeners();
    } catch (e) {
      await stopReceiving();
      _state = ReceiverState.error;
      _errorMessage = 'Failed to start local server: $e';
      notifyListeners();
    }
  }

  Future<void> stopReceiving() async {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    await _connectivitySub?.cancel();
    _connectivitySub = null;

    await _httpServer.stop();
    await PlatformBridge.stopLocalHotspot();
    _hotspotInfo = null;
    await PlatformBridge.stopForegroundService();
    try {
      await WakelockPlus.disable();
    } catch (_) {}

    if (_state != ReceiverState.error) {
      _state = ReceiverState.idle;
      _errorMessage = null;
    }
    notifyListeners();
  }

  Future<void> restartSession() async {
    await stopReceiving();
    await startReceiving();
  }

  void clearError() {
    _errorMessage = null;
    if (_state == ReceiverState.error) {
      _state = ReceiverState.idle;
    }
    notifyListeners();
  }

  void _startSessionWatchers() {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      final active = _sessionManager.activeSession;
      if (active == null) return;
      if (active.isExpired) {
        final hasActiveTransfer =
            _uploadCoordinator.activeBatch != null &&
            !_uploadCoordinator.activeBatch!.isAllCompleted;
        if (!hasActiveTransfer) {
          await stopReceiving();
          _state = ReceiverState.error;
          _errorMessage = 'Receiving session expired. Tap Start Receiving to generate a fresh QR code.';
          notifyListeners();
          return;
        }
      }
      notifyListeners();
    });

    _connectivitySub?.cancel();
    _connectivitySub = Connectivity().onConnectivityChanged.listen((
      results,
    ) async {
      if (_state != ReceiverState.listening) return;
      // Direct Local-Only Hotspot uses its own dedicated SoftAP interface, independent of router Wi-Fi state
      if (_mode == ReceiveConnectionMode.directHotspot) return;

      final current = _sessionManager.activeSession;
      if (current == null) return;

      final currentIface = await NetworkUtils.findLocalWifiOrHotspotInterface();
      if (currentIface == null) {
        await stopReceiving();
        _state = ReceiverState.error;
        _errorMessage = 'Wi-Fi connection lost. Reconnect to Wi-Fi and start receiving again.';
        notifyListeners();
        return;
      }

      if (currentIface.address.address != current.boundIp) {
        await stopReceiving();
        _state = ReceiverState.error;
        _errorMessage =
            'Wi-Fi IP address changed (${current.boundIp} → ${currentIface.address.address}). Start receiving again to update the QR code.';
        notifyListeners();
      }
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _connectivitySub?.cancel();
    super.dispose();
  }
}
