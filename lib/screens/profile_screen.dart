import 'dart:io';

import 'package:image/image.dart' as img;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:google_sign_in/google_sign_in.dart';
import '../models/profile_models.dart';
import '../models/pending_avatar_upload.dart';
import '../services/auth_service.dart';
import '../services/profile_service.dart';
import '../services/schedule_service.dart';
import '../theme/app_theme.dart';
import '../navigation/app_routes.dart';
import '../viewmodels/profile_view_model.dart';
import 'edit_profile_sheet.dart';
import '../services/photo_storage_service.dart';
import '../utils/media_url.dart';
import '../analytics/analytics_facade.dart';
import '../analytics/analytics_feature_catalog.dart';
import '../analytics/analytics_screen_catalog.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _authService = AuthService();
  late final ProfileViewModel _profileViewModel;
  final _picker = ImagePicker();
  final _scheduleService = ScheduleService();
  bool _isLoggingOut = false;
  bool _isLoading = true;
  bool _isSyncing = false;
  bool _googleConnected = false;
  String? _errorMessage;
  UserProfile? _profile;

  final List<String> days = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie'];
  int selectedDay = (DateTime.now().weekday - 1).clamp(0, 4);
  late final List<DateTime> _weekdays = _currentWeekdays();
  List<DayGaps> _weekGaps = const [];

  @override
  void initState() {
    super.initState();
    _profileViewModel = ProfileViewModel();
    _profileViewModel.addListener(_onProfileViewModelChanged);
    _loadProfile();
  }

  @override
  void dispose() {
    _profileViewModel.removeListener(_onProfileViewModelChanged);
    _profileViewModel.dispose();
    super.dispose();
  }

  void _onProfileViewModelChanged() {
    if (!mounted) return;
    final profile = _profileViewModel.profile;
    setState(() {
      if (profile != null) _profile = profile;
    });
  }

  List<DateTime> _currentWeekdays() {
    final today = DateTime.now();
    final monday = today.subtract(Duration(days: today.weekday - 1));
    return List.generate(5, (index) {
      final date = monday.add(Duration(days: index));
      return DateTime(date.year, date.month, date.day);
    });
  }

  String get initials {
    final parts = (_profile?.name ?? '').trim().split(' ');
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    String letters = parts[0][0];
    if (parts.length > 1) letters += parts[1][0];
    return letters.toUpperCase();
  }

  void openEdit() {
    showEditProfile(
      context: context,
      currentName: _profile?.name ?? '',
      currentDescription: _profile?.bio ?? '',
      currentAvatarUrl: _profile?.avatarUrl,
      currentLocalAvatarPath: _profileViewModel.shouldShowLocalAvatar
          ? _profileViewModel.localAvatarPath
          : null,
      onPickImage: _pickProfilePhoto,
      onExportAvatar: _exportProfilePhoto,
      // Devuelve null si guardó bien, o el mensaje de error para mostrarlo
      // dentro del sheet.
      onSave: (newName, newDescription) async {
        final profile = await _profileViewModel.updateProfile(
          name: newName.trim(),
          bio: newDescription.trim(),
        );
        if (profile == null) {
          return _profileViewModel.errorMessage ??
              'No pudimos actualizar tu perfil.';
        }
        if (mounted) setState(() => _profile = profile);
        return null;
      },
    );
  }

  // Permite seleccionar desde cámara o galería. La imagen se normaliza a
  // JPEG antes de subirla para evitar errores por formatos HEIC/WEBP/etc.
  Future<String?> _pickProfilePhoto(ImageSource source) async {
    XFile? photo;
    try {
      photo = await _picker.pickImage(
        source: source,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 85,
        preferredCameraDevice: CameraDevice.front,
      );
    } catch (_) {
      throw ProfileException(
        source == ImageSource.camera
            ? 'No pudimos abrir la cámara.'
            : 'No pudimos abrir la galería.',
      );
    }
    if (photo == null) return null;

    String savedPath;
    try {
      // Flutter's dart:ui no permite codificar directamente a JPEG.
      // Usamos package:image para decodificar la foto y volverla a codificar.
      final originalBytes = await photo.readAsBytes();
      final decodedImage = img.decodeImage(originalBytes);
      if (decodedImage == null) {
        throw const FormatException(
          'El archivo seleccionado no es una imagen válida.',
        );
      }
      final orientedImage = img.bakeOrientation(decodedImage);
      final jpegBytes = img.encodeJpg(orientedImage, quality: 85);
      final saved = await PhotoStorageService().savePhotoBytes(jpegBytes);
      savedPath = saved.path;
    } catch (_) {
      throw const ProfileException(
        'La imagen no se pudo procesar. Prueba con otra foto.',
      );
    }

    try {
      await _profileViewModel.queueAvatarUpload(savedPath);
      if (source == ImageSource.camera) {
        AnalyticsFacade.instance.trackFeatureUsed(
          feature: AnalyticsFeatureCatalog.profileAvatar,
          action: AnalyticsFeatureCatalog.takeAvatarPhotoAction,
          screen: AnalyticsScreenCatalog.profile,
        );
      } else if (source == ImageSource.gallery) {
        AnalyticsFacade.instance.trackFeatureUsed(
          feature: AnalyticsFeatureCatalog.profileAvatar,
          action: AnalyticsFeatureCatalog.selectAvatarFromGalleryAction,
          screen: AnalyticsScreenCatalog.profile,
        );
      }
      return savedPath;
    } on ProfileException {
      rethrow;
    } catch (error) {
      throw ProfileException(error.toString());
    }
  }

  Future<void> _exportProfilePhoto() async {
    try {
      await _profileViewModel.exportAvatarToGallery();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Foto guardada en el dispositivo.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_profileViewModel.errorMessage ?? error.toString()),
        ),
      );
    }
  }

  ImageProvider? get _avatarImageProvider {
    final localPath = _profileViewModel.localAvatarPath;
    if (_profileViewModel.shouldShowLocalAvatar && localPath != null) {
      return FileImage(File(localPath));
    }
    final avatarUrl = _profile?.avatarUrl;
    if (avatarUrl == null || avatarUrl.isEmpty) return null;
    final resolvedUrl = resolveMediaUrl(avatarUrl);
    return resolvedUrl == null ? null : NetworkImage(resolvedUrl);
  }

  String? get _avatarStatusMessage {
    switch (_profileViewModel.avatarUploadStatus) {
      case AvatarUploadStatus.pending:
        return _profileViewModel.avatarUploadError == null
            ? 'Foto pendiente de sincronización'
            : 'Pendiente de sincronización. Se reintentará cuando haya conexión.';
      case AvatarUploadStatus.processing:
        return 'Subiendo foto...';
      case AvatarUploadStatus.failed:
        return _profileViewModel.avatarUploadError ??
            'No se pudo sincronizar la foto. Selecciona otra imagen o reintenta.';
      case null:
        return null;
    }
  }

  Future<void> _loadProfile() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      debugPrint('[PROFILE][1] Cargando perfil');

      final profile = await _profileViewModel.load();

      if (profile == null) {
        throw ProfileException(
          _profileViewModel.errorMessage ?? 'No pudimos cargar tu perfil.',
        );
      }

      await _loadSchedule(); //Cargamos el calendario que tenga el usuario.

      if (!mounted) return;

      setState(() {
        _profile = profile;
        _isLoading = false;
      });

      debugPrint('[PROFILE][2] Perfil cargado');
    } on ProfileException catch (error) {
      //Profile error
      if (!mounted) return;

      setState(() {
        _isLoading = false;
        _errorMessage = error.message;
      });

      debugPrint('[PROFILE][ERROR] ${error.message}');
    } catch (error, stackTrace) {
      //Catch errores generales
      debugPrint('[PROFILE][ERROR][INESPERADO] $error');
      debugPrintStack(stackTrace: stackTrace);

      if (!mounted) return;

      setState(() {
        _isLoading = false;
        _errorMessage = 'No pudimos cargar los datos del perfil.';
      });
    }
  }

  Future<void> _loadSchedule() async {
    debugPrint('[SCHEDULE][1] Consultando estado de Google');

    try {
      final status = await _scheduleService.getGoogleStatus();
      _googleConnected = status.connected;

      debugPrint('[SCHEDULE][2] Estado de Google: $_googleConnected');
    } catch (error, stackTrace) {
      _googleConnected = false;

      debugPrint('[SCHEDULE][ERROR][STATUS] $error');
      debugPrintStack(stackTrace: stackTrace);
    }

    final gaps = <DayGaps>[];

    for (final date in _weekdays) {
      debugPrint('[SCHEDULE] Consultando $date');

      try {
        final result = await _scheduleService.getGaps(date: date);
        gaps.add(result);

        final freeRanges = result.free
            .map((gap) {
              final start = gap.start.toLocal();
              final end = gap.end.toLocal();

              return '${_time(start)} - ${_time(end)}';
            })
            .join(' | ');

        debugPrint(
          '[SCHEDULE][GAPS][DATA] '
          'requested=${date.toString().split(' ').first} '
          'response=${result.date.toString().split(' ').first} '
          'timezone=${result.timezone} '
          'freeCount=${result.free.length} '
          'ranges=[$freeRanges]',
        );

        debugPrint('[SCHEDULE] Horario cargado: $date');
      } catch (error, stackTrace) {
        debugPrint('[SCHEDULE][ERROR][GAPS] Fecha: $date');
        debugPrint('Error: $error');
        debugPrintStack(stackTrace: stackTrace);
      }
    }

    _weekGaps = gaps;

    debugPrint(
      '[SCHEDULE][FINAL] Días cargados: '
      '${gaps.length}/${_weekdays.length}',
    );
  }

  Future<void> _connectCalendar() async {
    debugPrint('[CALENDAR][1] Inicio de conexión');

    if (_isSyncing) return; //Si ya esta en proceso se ignora

    setState(() => _isSyncing = true);

    try {
      debugPrint('[CALENDAR][2] Obteniendo cuenta de Google');

      final account = await _authService.googleAccountForCalendar();

      // El backend necesita ambos permisos explícitos: eventos y lista de calendarios.
      const scopes = [
        'https://www.googleapis.com/auth/calendar.events.readonly',
        'https://www.googleapis.com/auth/calendar.calendarlist.readonly',
      ];

      debugPrint('[CALENDAR][3] Solicitando permisos de Calendar');

      final authorization = await account.authorizationClient.authorizeServer(
        scopes,
      );

      final authCode = authorization?.serverAuthCode;

      if (authCode == null || authCode.isEmpty) {
        throw const ScheduleException(
          'Google no devolvió un código de autorización del servidor. '
          'Comprueba el Client ID OAuth web y la configuración de Google.',
        );
      }

      // El authcode no se imprime por consola por temas de seguridad
      debugPrint('[CALENDAR][4] Código recibido; enviando al backend');

      final result = await _scheduleService.syncGoogle(authCode: authCode);
      AnalyticsFacade.instance.trackFeatureUsed(
        feature: AnalyticsFeatureCatalog.calendarSync,
        action: AnalyticsFeatureCatalog.connectCalendarAction,
        screen: AnalyticsScreenCatalog.profile,
      );

      debugPrint('[CALENDAR][5] Sincronización aceptada por el backend');
      debugPrint(
        '[CALENDAR][5] Resultado: '
        'importados=${result.imported}, '
        'ignorados=${result.skippedEvents}, '
        'calendarios=${result.calendars}',
      );

      await _loadSchedule();

      debugPrint('[CALENDAR][6] Horarios actualizados');

      if (mounted) {
        Navigator.pop(context);
      }
    } on GoogleSignInException catch (error, stackTrace) {
      //Catch de error por SignIn
      debugPrint('[CALENDAR][ERROR][GOOGLE]');
      debugPrint('Código: ${error.code}');
      debugPrint('Descripción: ${error.description}');
      debugPrintStack(stackTrace: stackTrace);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Error de Google: ${error.description ?? error.code.name}',
            ),
          ),
        );
      }
    } on ScheduleException catch (error, stackTrace) {
      //Catch de error Schedule
      debugPrint('[CALENDAR][ERROR][SCHEDULE]');
      debugPrint('HTTP: ${error.statusCode}');
      debugPrint('Mensaje: ${error.message}');
      debugPrintStack(stackTrace: stackTrace);

      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } on AuthException catch (error, stackTrace) {
      //Catch de error de auth
      debugPrint('[CALENDAR][ERROR][AUTH]');
      debugPrint('HTTP: ${error.statusCode}');
      debugPrint('Mensaje: ${error.message}');
      debugPrintStack(stackTrace: stackTrace);

      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } catch (error, stackTrace) {
      //Catch de otros errores
      debugPrint('[CALENDAR][ERROR][INESPERADO] $error');
      debugPrintStack(stackTrace: stackTrace);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Falló la conexión con Google Calendar. '
              'Revisa los registros de depuración.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSyncing = false);
      }

      debugPrint('[CALENDAR] Fin del proceso de conexión');
    }
  }

  Future<void> _logout() async {
    setState(() => _isLoggingOut = true);
    try {
      await _authService.logout();
    } on AuthException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      authSession.setUnauthenticated();
      if (mounted) {
        setState(() => _isLoggingOut = false);
      }
    }
  }

  Future<void> _refreshCalendar() async {
    debugPrint('[CALENDAR][REFRESH][1] Inicio');

    if (_isSyncing) return; //Evita reintentos si ya se esta procesando

    setState(() => _isSyncing = true);

    try {
      debugPrint('[CALENDAR][REFRESH][2] Solicitando actualización');

      final result = await _scheduleService
          .refreshGoogle(); //Mira si hay cambios nuevos que actualizar
      AnalyticsFacade.instance.trackFeatureUsed(
        feature: AnalyticsFeatureCatalog.calendarSync,
        action: AnalyticsFeatureCatalog.refreshCalendarAction,
        screen: AnalyticsScreenCatalog.profile,
      );

      debugPrint('[CALENDAR][REFRESH][3] Actualización exitosa');
      debugPrint('[CALENDAR][REFRESH][3] Resultado: $result');

      await _loadSchedule(); //Carga los cambios nuevos

      if (mounted) {
        Navigator.pop(context);
      }
    } on ScheduleException catch (error, stackTrace) {
      debugPrint(
        '[CALENDAR][REFRESH][ERROR] '
        'HTTP ${error.statusCode}: ${error.message}',
      );
      debugPrintStack(stackTrace: stackTrace);

      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } on AuthException catch (error, stackTrace) {
      debugPrint('[CALENDAR][REFRESH][AUTH] ${error.message}');
      debugPrintStack(stackTrace: stackTrace);

      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } catch (error, stackTrace) {
      debugPrint('[CALENDAR][REFRESH][INESPERADO] $error');
      debugPrintStack(stackTrace: stackTrace);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No fue posible actualizar Google Calendar.'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSyncing = false);
      }
    }
  }

  void _openCalendarSync() {
    debugPrint('[CALENDAR][SHEET][1] Abriendo panel');
    debugPrint('[CALENDAR][SHEET] Conectado: $_googleConnected');

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            return _CalendarSyncSheet(
              connected: _googleConnected,
              isLoading: _isSyncing,
              onConnect: () async {
                debugPrint('[CALENDAR][SHEET] Pulsado conectar');

                final operation = _connectCalendar();
                setSheetState(() {});

                await operation;

                if (sheetContext.mounted) {
                  setSheetState(() {});
                }
              },
              onRefresh: () async {
                debugPrint('[CALENDAR][SHEET] Pulsado actualizar');

                final operation = _refreshCalendar();
                setSheetState(() {});

                await operation;

                if (sheetContext.mounted) {
                  setSheetState(() {});
                }
              },
            );
          },
        );
      },
    ).whenComplete(() {
      debugPrint('[CALENDAR][SHEET][FINAL] Panel cerrado');
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final selectedDate = _weekdays[selectedDay];
    DayGaps? selectedDayGaps;

    for (final gaps in _weekGaps) {
      if (gaps.date.year == selectedDate.year &&
          gaps.date.month == selectedDate.month &&
          gaps.date.day == selectedDate.day) {
        selectedDayGaps = gaps;
        break;
      }
    }

    // El backend devuelve solamente los intervalos libres. La pantalla calcula
    // su complemento dentro de la jornada (06:00-22:00) para visualizar también
    // los periodos ocupados, sin etiquetar todos los intervalos como "LIBRE".
    final scheduleSegments = _buildScheduleSegments(
      selectedDate,
      selectedDayGaps,
    );
    final freeIntervals = scheduleSegments
        .where((segment) => segment.isFree)
        .map((segment) => FreeInterval(start: segment.start, end: segment.end))
        .toList(growable: false);
    final freeWindows = freeIntervals.length;

    return Scaffold(
      backgroundColor: Colors.white,
      body: Column(
        children: [
          Container(
            width: double.infinity,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFF9AD6F2), Color(0xFFCBE9F8)],
              ),
            ),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            child: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Stack(
                        children: [
                          CircleAvatar(
                            radius: 34,
                            backgroundColor: AppColors.blue,
                            backgroundImage: _avatarImageProvider,
                            child: _avatarImageProvider == null
                                ? Text(
                                    initials,
                                    style: const TextStyle(
                                      fontSize: 22,
                                      color: Colors.white,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  )
                                : null,
                          ),
                          Positioned(
                            right: 2,
                            bottom: 2,
                            child: Container(
                              width: 14,
                              height: 14,
                              decoration: BoxDecoration(
                                color: AppColors.green,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _profile?.name ?? '',
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _profile?.bio ?? '',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF4A5A66),
                              ),
                            ),
                            if (_avatarStatusMessage != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  _avatarStatusMessage!,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF4A5A66),
                                  ),
                                ),
                              ),
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              onPressed: openEdit,
                              icon: const Icon(Icons.edit_outlined, size: 14),
                              label: const Text(
                                'Editar perfil',
                                style: TextStyle(fontSize: 12),
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF3D4D59),
                                backgroundColor: const Color(0x66FFFFFF),
                                side: const BorderSide(color: Colors.white),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                              child: SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  onPressed: _isLoggingOut ? null : _logout,
                                  icon: const Icon(Icons.logout, size: 17),
                                  label: Text(
                                    _isLoggingOut
                                        ? 'Cerrando sesión...'
                                        : 'Cerrar sesión',
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    decoration: BoxDecoration(
                      color: const Color(0x55FFFFFF),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Row(
                      children: [
                        statItem(Icons.bolt, '—', 'Actividades'),
                        statItem(Icons.people, '—', 'Amigos'),
                        statItem(
                          Icons.hourglass_bottom,
                          _hoursFor(freeIntervals),
                          'Horas libres',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Container(
              width: double.infinity,
              transform: Matrix4.translationValues(0, -12, 0),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              padding: const EdgeInsets.all(16),
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Mi horario',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _calendarAction(),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.greenLight,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: const Color(0xFFBDE8CE)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.circle,
                                size: 8,
                                color: AppColors.green,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '$freeWindows espacios libres',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.green,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () =>
                          Navigator.pushNamed(context, AppRoutes.calendar),
                      icon: const Icon(Icons.calendar_month_outlined),
                      label: const Text('Ver mi agenda de actividades'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF263746),
                        side: BorderSide(
                          color: AppColors.blue.withValues(alpha: 0.8),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  Card(
                    elevation: 0,
                    color: const Color(0xFFF5F9FC),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                        color: AppColors.blue.withValues(alpha: 0.35),
                      ),
                    ),
                    child: ListTile(
                      leading: const Icon(
                        Icons.notifications_outlined,
                        color: AppColors.blue,
                      ),
                      title: const Text(
                        'Recordatorios',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: const Text(
                        'Configura tus avisos de actividades',
                        style: TextStyle(fontSize: 12),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () {
                        Navigator.pushNamed(
                          context,
                          AppRoutes.activityReminders,
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (_errorMessage != null) _calendarError(_errorMessage!),
                  const SizedBox(height: 14),
                  Row(
                    children: List.generate(days.length, (i) {
                      final isSelected = i == selectedDay;
                      return Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => selectedDay = i),
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? AppColors.rosewood
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(20),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x14000000),
                                  blurRadius: 6,
                                ),
                              ],
                            ),
                            child: Center(
                              child: Text(
                                days[i],
                                style: TextStyle(
                                  fontSize: 13,
                                  color: isSelected
                                      ? Colors.white
                                      : const Color(0xFF444444),
                                  fontWeight: isSelected
                                      ? FontWeight.w600
                                      : FontWeight.normal,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 14),
                  if (selectedDayGaps == null)
                    _emptySchedule(
                      'No fue posible cargar el horario de este día.',
                    )
                  else
                    ...scheduleSegments.map(_scheduleCard),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<_ScheduleSegment> _buildScheduleSegments(
    DateTime date,
    DayGaps? dayGaps,
  ) {
    if (dayGaps == null) return const [];

    // Estos límites corresponden a app.schedule.day-start/day-end del backend.
    // Si cambias esa configuración, actualiza también estos dos valores.
    final dayStart = DateTime(date.year, date.month, date.day, 6);
    final dayEnd = DateTime(date.year, date.month, date.day, 22);

    final freeIntervals = <FreeInterval>[];

    for (final interval in dayGaps.free) {
      final start = interval.start.isBefore(dayStart)
          ? dayStart
          : interval.start;
      final end = interval.end.isAfter(dayEnd) ? dayEnd : interval.end;

      if (end.isAfter(start)) {
        freeIntervals.add(FreeInterval(start: start, end: end));
      }
    }

    freeIntervals.sort((a, b) => a.start.compareTo(b.start));

    // Normaliza intervalos duplicados o solapados antes de obtener el complemento.
    final normalizedFree = <FreeInterval>[];
    for (final interval in freeIntervals) {
      if (normalizedFree.isEmpty) {
        normalizedFree.add(interval);
        continue;
      }

      final previous = normalizedFree.last;
      if (!interval.start.isAfter(previous.end)) {
        final mergedEnd = interval.end.isAfter(previous.end)
            ? interval.end
            : previous.end;
        normalizedFree[normalizedFree.length - 1] = FreeInterval(
          start: previous.start,
          end: mergedEnd,
        );
      } else {
        normalizedFree.add(interval);
      }
    }

    final segments = <_ScheduleSegment>[];
    var cursor = dayStart;

    for (final interval in normalizedFree) {
      if (interval.start.isAfter(cursor)) {
        segments.add(
          _ScheduleSegment(start: cursor, end: interval.start, isFree: false),
        );
      }

      segments.add(
        _ScheduleSegment(
          start: interval.start,
          end: interval.end,
          isFree: true,
        ),
      );

      if (interval.end.isAfter(cursor)) {
        cursor = interval.end;
      }
    }

    if (cursor.isBefore(dayEnd)) {
      segments.add(_ScheduleSegment(start: cursor, end: dayEnd, isFree: false));
    }

    return segments;
  }

  Widget statItem(IconData icon, String number, String label) {
    return Expanded(
      child: Column(
        children: [
          Icon(icon, size: 14, color: const Color(0xFFE0A93B)),
          const SizedBox(height: 4),
          Text(
            number,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w500),
          ),
          Text(
            label,
            style: const TextStyle(fontSize: 11, color: Color(0xFF4A5A66)),
          ),
        ],
      ),
    );
  }

  Widget _calendarAction() {
    return OutlinedButton.icon(
      onPressed: _isSyncing ? null : _openCalendarSync,
      icon: Icon(
        _googleConnected
            ? Icons.check_circle_outline
            : Icons.calendar_month_outlined,
        size: 16,
      ),
      label: Text(
        _isSyncing
            ? 'Sincronizando...'
            : _googleConnected
            ? 'Google Calendar'
            : 'Conectar calendario',
        style: const TextStyle(fontSize: 11),
      ),
      style: OutlinedButton.styleFrom(
        foregroundColor: _googleConnected ? AppColors.green : AppColors.blue,
        side: BorderSide(
          color: _googleConnected ? const Color(0xFFBDE8CE) : AppColors.blue,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      ),
    );
  }

  Widget _calendarError(String message) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF1F1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, size: 16, color: Colors.redAccent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(fontSize: 12, color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptySchedule(String message) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 24),
      child: Column(
        children: [
          const Icon(
            Icons.event_busy_outlined,
            size: 36,
            color: AppColors.grey,
          ),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14, color: AppColors.grey),
          ),
        ],
      ),
    );
  }

  String _hoursFor(List<FreeInterval> gaps) {
    final minutes = gaps.fold<int>(
      0,
      (total, gap) => total + gap.end.difference(gap.start).inMinutes,
    );
    return '${(minutes / 60).toStringAsFixed(1)}h';
  }

  String _time(DateTime date) {
    final hour = date.hour.toString().padLeft(2, '0');
    final minute = date.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  Widget _scheduleCard(_ScheduleSegment segment) {
    final isFree = segment.isFree;
    final accentColor = isFree ? AppColors.green : const Color(0xFFB45309);
    final backgroundColor = isFree
        ? AppColors.greenLight
        : const Color(0xFFFFF4E5);
    final borderColor = isFree
        ? const Color(0xFFBDE8CE)
        : const Color(0xFFF3D2A5);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: IntrinsicHeight(
        child: Row(
          children: [
            Container(width: 4, color: accentColor),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            isFree ? 'Espacio libre' : 'Horario ocupado',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: accentColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: accentColor,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            isFree ? 'LIBRE' : 'OCUPADO',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Icon(
                          Icons.access_time,
                          size: 14,
                          color: AppColors.grey,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${_time(segment.start)} - ${_time(segment.end)}',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScheduleSegment {
  const _ScheduleSegment({
    required this.start,
    required this.end,
    required this.isFree,
  });

  final DateTime start;
  final DateTime end;
  final bool isFree;
}

class _CalendarSyncSheet extends StatelessWidget {
  const _CalendarSyncSheet({
    required this.connected,
    required this.isLoading,
    required this.onConnect,
    required this.onRefresh,
  });

  final bool connected;
  final bool isLoading;
  final VoidCallback onConnect;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFD5D9DD),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              const Icon(Icons.calendar_month, color: AppColors.blue),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Google Calendar',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            connected
                ? 'Tus eventos se usan para identificar horarios ocupados y calcular tus espacios libres.'
                : 'Conecta Google Calendar para calcular tu horario real.',
            style: const TextStyle(fontSize: 13, color: AppColors.grey),
          ),
          const SizedBox(height: 18),
          if (isLoading)
            const Center(child: CircularProgressIndicator())
          else if (connected) ...[
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: onRefresh,
                icon: const Icon(Icons.sync),
                label: const Text('Actualizar calendario'),
              ),
            ),
          ] else
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: onConnect,
                icon: const Icon(Icons.link),
                label: const Text('Conectar Google Calendar'),
              ),
            ),
        ],
      ),
    );
  }
}
