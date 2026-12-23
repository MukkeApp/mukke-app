import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:typed_data';
import 'package:camera/camera.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import '../services/jarviz_service.dart';
import '../jarviz/memory.dart';
import '../jarviz/entry.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'dart:math' as math;
import 'dart:io';

import '../utils/constants.dart';

class MukkeAvatarScreen extends StatefulWidget {
  const MukkeAvatarScreen({super.key});

  @override
  State<MukkeAvatarScreen> createState() => _MukkeAvatarScreenState();
}

class _MukkeAvatarScreenState extends State<MukkeAvatarScreen>
    with TickerProviderStateMixin {
  // Camera & Permissions
  CameraController? _cameraController;
  bool _isCameraInitialized = false;
  bool _isMirrorMode = false;

  final FlutterTts _flutterTts = FlutterTts();

  // Firebase
  final _auth = FirebaseAuth.instance;
  final _firestore = FirebaseFirestore.instance;

  // Avatar State
  String _avatarName = 'Jarviz';
  final String _avatarMood = 'happy';
  Map<String, dynamic> _avatarPersonality = {
    'humor': 0.8,
    'empathy': 0.9,
    'creativity': 0.7,
    'supportiveness': 1.0,
  };

  // Animation Controllers
  late AnimationController _pulseController;
  late AnimationController _floatController;
  late AnimationController _glowController;
  late AnimationController _waveController;

  // UI State
  bool _isAnalyzing = false;
  bool _cameraBusy = false;

  @override
  void initState() {
    super.initState();
    _initializeAnimations();
    _initializeAvatar();
    _setupTTS();
  }

  void _initializeAnimations() {
    _pulseController = AnimationController(
      duration: const Duration(seconds: 2),
      vsync: this,
    )..repeat(reverse: true);

    _floatController = AnimationController(
      duration: const Duration(seconds: 3),
      vsync: this,
    )..repeat(reverse: true);

    _glowController = AnimationController(
      duration: const Duration(seconds: 1),
      vsync: this,
    )..repeat(reverse: true);

    _waveController = AnimationController(
      duration: const Duration(seconds: 4),
      vsync: this,
    )..repeat();
  }

  Future<void> _initializeAvatar() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return;

      // Lade Avatar-Einstellungen
      final doc = await _firestore
          .collection('users')
          .doc(user.uid)
          .collection('avatar')
          .doc('settings')
          .get();

      if (mounted && doc.exists) {
        setState(() {
          _avatarName = doc.data()?['name'] ?? 'Jarviz';
          _avatarPersonality = doc.data()?['personality'] ?? _avatarPersonality;
        });
      }

    } catch (e) {
      print('Avatar initialization error: $e');
    }
  }

  Future<void> _setupTTS() async {
    await _flutterTts.setLanguage('de-DE');
    await _flutterTts.setSpeechRate(0.5);
    await _flutterTts.setVolume(1.0);
    await _flutterTts.setPitch(1.0);
  }

  Future<void> _releaseCamera() async {
    final old = _cameraController;
    _cameraController = null;
    _isCameraInitialized = false;
    await old?.dispose();
  }

  void _showPermissionDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surfaceDark,
        title: const Text(
          'Berechtigungen benötigt',
          style: TextStyle(color: Colors.white),
        ),
        content: const Text(
          'Für den Spiegel braucht Mukke Zugriff auf die Kamera.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Später'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              openAppSettings();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
            ),
            child: const Text('Einstellungen öffnen'),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleMirrorMode() async {
    if (_cameraBusy || _isAnalyzing) return;
    if (_isMirrorMode) {
      setState(() => _isMirrorMode = false);
      await _releaseCamera();
      return;
    }
    _cameraBusy = true;
    try {
      final permission = await Permission.camera.request();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (!permission.isGranted) {
        _showPermissionDialog();
        return;
      }
      final cameras = await availableCameras();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final lens = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );
      final camera = CameraController(lens, ResolutionPreset.high, enableAudio: false);
      _cameraController = camera;
      await camera.initialize();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) {
        await _releaseCamera();
        return;
      }
      setState(() {
        _isMirrorMode = true;
        _isCameraInitialized = true;
      });
      HapticFeedback.mediumImpact();
    } catch (_) {
      await _releaseCamera();
      if (mounted) _showPermissionDialog();
    } finally {
      _cameraBusy = false;
    }
  }

  Future<void> _analyzeOutfit() async {
    final camera = _cameraController;
    if (!_isMirrorMode || camera == null || _isAnalyzing) return;
    final api = context.read<JarvizService>();
    final uid = _auth.currentUser?.uid;
    if (uid == null) return;
    final yes = await confirmAction(context, 'Outfit analysieren?',
        'Ein Foto wird jetzt aufgenommen und über den lokalen Server zur '
        'Stilberatung an OpenAI gesendet. Es können API-Kosten anfallen.',
        yes: 'Foto aufnehmen und senden');
    if (!yes || !mounted || !_isMirrorMode || _auth.currentUser?.uid != uid) return;
    setState(() => _isAnalyzing = true);
    try {
      if (await api.modelAvailable() != true) throw StateError('Offline');
      if (!mounted || ModalRoute.of(context)?.isCurrent != true || !_isMirrorMode) return;
      final image = await camera.takePicture();
      final bytes = await _readAndRemove(image.path);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true ||
          !_isMirrorMode || _auth.currentUser?.uid != uid) return;
      final analysis = await api.analyzeOutfit(bytes);
      if (mounted && ModalRoute.of(context)?.isCurrent == true && _isMirrorMode) {
        _showStyleAnalysis(analysis);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Keine Bildanalyse möglich. Prüfe Server, Modell und Kamera.'),
        ));
      }
    } finally {
      if (mounted) setState(() => _isAnalyzing = false);
    }
  }

  Future<Uint8List> _readAndRemove(String path) async {
    final file = File(path);
    try {
      return await file.readAsBytes();
    } finally {
      await file.delete();
    }
  }

  void _showStyleAnalysis(String analysis) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => Container(
        height: MediaQuery.of(context).size.height * 0.7,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              AppColors.surfaceDark,
              AppColors.background,
            ],
          ),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(30),
            topRight: Radius.circular(30),
          ),
          border: Border.all(
            color: AppColors.primary.withOpacity(0.3),
            width: 2,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Container(
                width: 60,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white30,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 24),

              // Avatar Icon
              Container(
                width: 100,
                height: 100,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    colors: [
                      AppColors.primary,
                      AppColors.accent,
                    ],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primary.withOpacity(0.5),
                      blurRadius: 20,
                      spreadRadius: 5,
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.face,
                  size: 60,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 24),

              Text(
                'Style-Analyse von $_avatarName',
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 20),

              Expanded(
                child: SingleChildScrollView(
                  child: Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.05),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: Colors.white.withOpacity(0.1),
                      ),
                    ),
                    child: Text(
                      analysis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        height: 1.6,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),

              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        _analyzeOutfit();
                      },
                      icon: const Icon(Icons.refresh),
                      label: const Text('Neue Analyse'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        _saveStyleAdvice(analysis);
                      },
                      icon: const Icon(Icons.save),
                      label: const Text('Speichern'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.accent,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

  }

  Future<void> _saveStyleAdvice(String advice) async {
    try {
      final user = _auth.currentUser;
      if (user == null) return;

      await _firestore
          .collection('users')
          .doc(user.uid)
          .collection('style_history')
          .add({
        'advice': advice,
        'timestamp': FieldValue.serverTimestamp(),
        'avatarMood': _avatarMood,
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Style-Tipp gespeichert!'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      print('Save error: $e');
    }
  }

  Future<void> _openAssistant() async {
    if (_isAnalyzing || _cameraBusy) return;
    if (_isMirrorMode) await _toggleMirrorMode();
    if (mounted) Navigator.of(context).pushNamed(assistantRoute);
  }

  Future<void> _speak(String text) async {
    await _flutterTts.speak(text);
  }

  IconData _getAvatarIcon() {
    switch (_avatarMood) {
      case 'happy':
        return Icons.sentiment_very_satisfied;
      case 'excited':
        return Icons.sentiment_very_satisfied_outlined;
      case 'empathetic':
        return Icons.sentiment_satisfied;
      case 'helpful':
        return Icons.support_agent;
      default:
        return Icons.face;
    }
  }

  void _showStyleHistory() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => StyleHistoryScreen(avatarName: _avatarName),
      ),
    );
  }

  void _showAvatarSettings() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => Container(
        height: MediaQuery.of(context).size.height * 0.8,
        decoration: const BoxDecoration(
          color: AppColors.surfaceDark,
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(30),
            topRight: Radius.circular(30),
          ),
        ),
        child: AvatarSettingsSheet(
          avatarName: _avatarName,
          personality: _avatarPersonality,
          onSave: (name, personality) {
            setState(() {
              _avatarName = name;
              _avatarPersonality = personality;
            });
            _saveAvatarSettings();
          },
        ),
      ),
    );
  }

  Future<void> _saveAvatarSettings() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return;

      await _firestore
          .collection('users')
          .doc(user.uid)
          .collection('avatar')
          .doc('settings')
          .set({
        'name': _avatarName,
        'personality': _avatarPersonality,
        'updatedAt': FieldValue.serverTimestamp(),
      });

      _speak(
          'Super! Ich bin jetzt $_avatarName und freue mich auf unsere gemeinsame Zeit!');
    } catch (e) {
      print('Save settings error: $e');
    }
  }

  Widget _buildMirrorOverlay() {
    return Stack(
      children: [
        // Camera Preview
        if (_cameraController != null && _isCameraInitialized)
          Positioned.fill(
            child: AspectRatio(
              aspectRatio: _cameraController!.value.aspectRatio,
              child: CameraPreview(_cameraController!),
            ),
          ),

        // Overlay UI
        Positioned.fill(
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color.fromRGBO(0, 0, 0, 0.7),
                  Colors.transparent,
                  Colors.transparent,
                  Color.fromRGBO(0, 0, 0, 0.7),
                ],
              ),
            ),
          ),
        ),

        // Top Controls
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  decoration: BoxDecoration(
                    color: const Color.fromRGBO(0, 0, 0, 0.5),
                    borderRadius: BorderRadius.circular(30),
                  ),
                  child: IconButton(
                    onPressed: _toggleMirrorMode,
                    icon: const Icon(
                      Icons.close,
                      color: Colors.white,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withOpacity(0.8),
                    borderRadius: BorderRadius.circular(30),
                  ),
                  child: Row(
                    children: const [
                      Icon(
                        Icons.videocam,
                        color: Colors.white,
                        size: 20,
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Spiegel-Modus',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        // Analysis Overlay
        if (_isAnalyzing)
          Positioned.fill(
            child: Container(
              color: Colors.black.withOpacity(0.8),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const CircularProgressIndicator(
                      valueColor:
                          AlwaysStoppedAnimation<Color>(AppColors.primary),
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'Analysiere dein Outfit...',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'KI-Magic in Arbeit ✨',
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.7),
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

        // Bottom Action Button
        if (!_isAnalyzing)
          Positioned(
            bottom: 40,
            left: 0,
            right: 0,
            child: Center(
              child: GestureDetector(
                onTap: _analyzeOutfit,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 16,
                  ),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [AppColors.primary, AppColors.accent],
                    ),
                    borderRadius: BorderRadius.circular(30),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.primary.withOpacity(0.5),
                        blurRadius: 20,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: const [
                      Icon(
                        Icons.camera,
                        color: Colors.white,
                      ),
                      SizedBox(width: 12),
                      Text(
                        'Outfit analysieren',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _releaseCamera();
    _pulseController.dispose();
    _floatController.dispose();
    _glowController.dispose();
    _waveController.dispose();
    _flutterTts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text('Mukke Avatar - $_avatarName'),
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            icon: Icon(
              Icons.chat,
              color: AppColors.primary,
            ),
            tooltip: 'Jarviz öffnen',
            onPressed: _openAssistant,
          ),
        ],
      ),
      body: Stack(
        children: [
          // Animierter Hintergrund
          AnimatedBuilder(
            animation: _waveController,
            builder: (context, child) {
              return CustomPaint(
                painter: AvatarBackgroundPainter(
                  animation: _waveController.value,
                  primaryColor: AppColors.primary,
                  accentColor: AppColors.accent,
                ),
                size: Size.infinite,
              );
            },
          ),

          // Hauptinhalt
          _buildMainView(),

          // Spiegel-Overlay
          if (_isMirrorMode) _buildMirrorOverlay(),
        ],
      ),
    );
  }

  Widget _buildMainView() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          // Avatar Display
          Stack(
            alignment: Alignment.center,
            children: [
              // Glow Effect
              AnimatedBuilder(
                animation: _glowController,
                builder: (context, child) {
                  return Container(
                    width: 200,
                    height: 200,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.primary
                              .withOpacity(0.5 * _glowController.value),
                          blurRadius: 50,
                          spreadRadius: 20,
                        ),
                        BoxShadow(
                          color: AppColors.accent
                              .withOpacity(0.3 * _glowController.value),
                          blurRadius: 30,
                          spreadRadius: 10,
                        ),
                      ],
                    ),
                  );
                },
              ),

              // Avatar Container
              AnimatedBuilder(
                animation: _floatController,
                builder: (context, child) {
                  return Transform.translate(
                    offset: Offset(
                        0, math.sin(_floatController.value * math.pi) * 10),
                    child: AnimatedBuilder(
                      animation: _pulseController,
                      builder: (context, child) {
                        return Transform.scale(
                          scale: 1.0 + (_pulseController.value * 0.05),
                          child: Container(
                            width: 150,
                            height: 150,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  AppColors.primary,
                                  AppColors.accent,
                                ],
                              ),
                              border: Border.all(
                                color: Colors.white.withOpacity(0.3),
                                width: 3,
                              ),
                            ),
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                // Avatar Face
                                Icon(
                                  _getAvatarIcon(),
                                  size: 80,
                                  color: Colors.white,
                                ),

                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ],
          ),

          const SizedBox(height: 32),

          // Avatar Name & Status
          Text(
            _avatarName,
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Dein persönlicher KI-Begleiter',
            style: TextStyle(
              fontSize: 16,
              color: Colors.white.withOpacity(0.7),
            ),
          ),

          const SizedBox(height: 40),

          // Feature Cards
          _buildFeatureCard(
            icon: Icons.camera_alt,
            title: 'Spiegel-Modus',
            subtitle: 'Outfit-Analyse & Style-Tipps',
            onTap: _toggleMirrorMode,
            gradient: [AppColors.primary, AppColors.accent],
          ),

          const SizedBox(height: 16),

          _buildFeatureCard(
            icon: Icons.mic,
            title: 'Sprachsteuerung',
            subtitle: 'Öffne den gemeinsamen Jarviz-Chat',
            onTap: _openAssistant,
            gradient: [AppColors.accent, Colors.purple],
          ),

          const SizedBox(height: 16),

          _buildFeatureCard(
            icon: Icons.style,
            title: 'Style-Historie',
            subtitle: 'Deine gespeicherten Looks',
            onTap: _showStyleHistory,
            gradient: [Colors.purple, AppColors.primary],
          ),

          const SizedBox(height: 16),

          _buildFeatureCard(
            icon: Icons.settings,
            title: 'Avatar anpassen',
            subtitle: 'Persönlichkeit & Aussehen',
            onTap: _showAvatarSettings,
            gradient: [Colors.orange, Colors.red],
          ),
        ],
      ),
    );
  }

  Widget _buildFeatureCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    required List<Color> gradient,
  }) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: gradient.map((c) => c.withOpacity(0.2)).toList(),
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: gradient[0].withOpacity(0.3),
            width: 2,
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: gradient),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                icon,
                color: Colors.white,
                size: 28,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: Colors.white.withOpacity(0.7),
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios,
              color: Colors.white.withOpacity(0.5),
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

// Style History Screen
class StyleHistoryScreen extends StatelessWidget {
  final String avatarName;

  const StyleHistoryScreen({
    super.key,
    required this.avatarName,
  });

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Style-Historie'),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance
            .collection('users')
            .doc(user?.uid)
            .collection('style_history')
            .orderBy('timestamp', descending: true)
            .snapshots(),
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(
                color: AppColors.primary,
              ),
            );
          }

          final docs = snapshot.data!.docs;

          if (docs.isEmpty) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.style_outlined,
                    size: 64,
                    color: Colors.white.withOpacity(0.3),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Noch keine Style-Tipps gespeichert',
                    style: TextStyle(
                      color: Colors.white.withOpacity(0.5),
                      fontSize: 18,
                    ),
                  ),
                ],
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: docs.length,
            itemBuilder: (context, index) {
              final data = docs[index].data() as Map<String, dynamic>;
              final timestamp = (data['timestamp'] as Timestamp?)?.toDate();

              return Container(
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      AppColors.primary.withOpacity(0.1),
                      AppColors.accent.withOpacity(0.1),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: AppColors.primary.withOpacity(0.3),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.style,
                          color: AppColors.accent,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          timestamp != null
                              ? '${timestamp.day}.${timestamp.month}.${timestamp.year}'
                              : 'Datum unbekannt',
                          style: TextStyle(
                            color: Colors.white.withOpacity(0.7),
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      data['advice'] ?? '',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

// Avatar Settings Sheet
class AvatarSettingsSheet extends StatefulWidget {
  final String avatarName;
  final Map<String, dynamic> personality;
  final Function(String, Map<String, dynamic>) onSave;

  const AvatarSettingsSheet({
    super.key,
    required this.avatarName,
    required this.personality,
    required this.onSave,
  });

  @override
  State<AvatarSettingsSheet> createState() => _AvatarSettingsSheetState();
}

class _AvatarSettingsSheetState extends State<AvatarSettingsSheet> {
  late TextEditingController _nameController;
  late Map<String, double> _personality;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.avatarName);
    _personality = Map<String, double>.from(
      widget.personality.map((key, value) => MapEntry(key, value.toDouble())),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 60,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white30,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 24),

            const Text(
              'Avatar anpassen',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 24),

            // Name
            TextField(
              controller: _nameController,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: 'Avatar Name',
                labelStyle: const TextStyle(color: Colors.white70),
                filled: true,
                fillColor: Colors.white.withOpacity(0.05),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(
                    color: AppColors.primary,
                    width: 2,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 32),

            const Text(
              'Persönlichkeit',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 16),

            // Persönlichkeits-Slider
            ..._personality.entries.map((entry) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _getPersonalityLabel(entry.key),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                        ),
                      ),
                      Text(
                        '${(entry.value * 100).toInt()}%',
                        style: const TextStyle(
                          color: AppColors.primary,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: AppColors.primary,
                      inactiveTrackColor: Colors.white.withOpacity(0.2),
                      thumbColor: AppColors.accent,
                      overlayColor: AppColors.accent.withOpacity(0.3),
                    ),
                    child: Slider(
                      value: entry.value,
                      onChanged: (value) {
                        setState(() {
                          _personality[entry.key] = value;
                        });
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
              );
            }),

            const SizedBox(height: 32),

            // Save Button
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () {
                  widget.onSave(_nameController.text, _personality);
                  Navigator.pop(context);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  'Speichern',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _getPersonalityLabel(String key) {
    switch (key) {
      case 'humor':
        return '😄 Humor';
      case 'empathy':
        return '❤️ Empathie';
      case 'creativity':
        return '🎨 Kreativität';
      case 'supportiveness':
        return '🤝 Unterstützung';
      default:
        return key;
    }
  }
}

// Background Painter
class AvatarBackgroundPainter extends CustomPainter {
  final double animation;
  final Color primaryColor;
  final Color accentColor;

  AvatarBackgroundPainter({
    required this.animation,
    required this.primaryColor,
    required this.accentColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.fill;

    // Animated Gradient Circles
    for (int i = 0; i < 3; i++) {
      final progress = (animation + i * 0.33) % 1.0;
      final radius = 100 + (i * 50.0);
      final opacity = (1 - progress) * 0.1;

      paint.shader = RadialGradient(
        colors: [
          i % 2 == 0
              ? primaryColor.withOpacity(opacity)
              : accentColor.withOpacity(opacity),
          Colors.transparent,
        ],
      ).createShader(Rect.fromCircle(
        center: Offset(
          size.width * (0.2 + i * 0.3),
          size.height * progress,
        ),
        radius: radius,
      ));

      canvas.drawCircle(
        Offset(
          size.width * (0.2 + i * 0.3),
          size.height * progress,
        ),
        radius,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
