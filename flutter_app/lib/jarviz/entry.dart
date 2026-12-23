import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/jarviz_service.dart';
import 'assistant_panel.dart';
import 'controller.dart';
import 'memory.dart';
import 'orb.dart';

const assistantRoute = '/jarviz';

/// Scope the navigator, transcript, pair token and in-flight requests to the
/// signed-in account. Changing users tears down every open assistant surface.
class JarvizSession extends StatefulWidget {
  const JarvizSession({super.key, required this.child});
  final Widget child;
  @override
  State<JarvizSession> createState() => _JarvizSessionState();
}

class _JarvizSessionState extends State<JarvizSession> {
  late final _auth = FirebaseAuth.instance;
  late final _changes = _auth.authStateChanges();

  @override
  Widget build(BuildContext context) => StreamBuilder<User?>(
    stream: _changes,
    initialData: _auth.currentUser,
    builder: (context, snap) {
      final uid = snap.data?.uid;
      if (uid == null) return widget.child;
      return ChangeNotifierProvider<JarvizController>(
        key: ValueKey(uid),
        create: (ctx) => JarvizController(ctx.read<JarvizService>(),
            LocalMemory(uid), () => FirebaseAuth.instance.currentUser?.uid == uid),
        child: widget.child,
      );
    },
  );
}

class JarvizScreen extends StatelessWidget {
  const JarvizScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<JarvizController?>();
    if (controller == null) {
      return Scaffold(appBar: AppBar(), body: const Center(child: Text('Bitte melde dich zuerst an.')));
    }
    return AssistantPanel(
      controller: controller,
      onClose: () => Navigator.of(context).maybePop(),
      onMemory: () => controller.manageMemory(context),
    );
  }
}

class JarvizLaunch extends StatelessWidget {
  const JarvizLaunch({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<JarvizController?>();
    if (chat == null) return const SizedBox.shrink();
    final astra = chat.persona == 'Astra';
    final accent = astra ? const Color(0xFFFF88D2) : const Color(0xFF66E5FF);
    final orb = JarvizOrb(size: compact ? 46 : 54, astra: astra, active: chat.busy);
    return Semantics(
      button: true, label: '${chat.persona} öffnen',
      child: Material(
        color: const Color(0xFF0B1222),
        shape: RoundedRectangleBorder(
          side: BorderSide(color: accent.withAlpha(145)),
          borderRadius: BorderRadius.circular(compact ? 30 : 20),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.of(context).pushNamed(assistantRoute),
          child: compact ? Padding(padding: const EdgeInsets.all(2), child: orb) : Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(children: [
              orb, const SizedBox(width: 12),
              Expanded(child: Column(
                mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(chat.persona.toUpperCase(), style: TextStyle(
                      color: accent, fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: 2)),
                  Text(chat.lines.isEmpty ? 'Sprechen oder schreiben' : 'Gespräch fortsetzen',
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 15)),
                ],
              )),
              const SizedBox(width: 8),
              Icon(Icons.graphic_eq_rounded, color: accent, size: 30),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Keep JARVIZ available in each module without taking over its Scaffold.
/// Drag along either edge to keep the module's controls accessible.
class WithJarviz extends StatefulWidget {
  const WithJarviz({super.key, required this.child});
  final Widget child;

  @override
  State<WithJarviz> createState() => _WithJarvizState();
}

class _WithJarvizState extends State<WithJarviz> {
  double _y = .65;
  bool _right = true;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      if (MediaQuery.viewInsetsOf(context).bottom == 0)
        SafeArea(child: LayoutBuilder(builder: (context, limits) {
          final travel = (limits.maxHeight - 60).clamp(1.0, double.infinity).toDouble();
          return Stack(children: [
            Positioned(
              top: travel * _y,
              right: _right ? 6 : null, left: _right ? null : 6,
              child: GestureDetector(
                onPanUpdate: (event) => setState(() {
                  _y = (_y + event.delta.dy / travel).clamp(0, 1).toDouble();
                  _right = event.globalPosition.dx > limits.maxWidth / 2;
                }),
                child: const JarvizLaunch(compact: true),
              ),
            ),
          ]);
        })),
    ],
  );
}
