import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/join_codes/space_code_controller.dart';
import 'package:fluffychat/features/navigation/token_params/add_course_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/student_invitations/pending_claims_consumer.dart';
import 'package:fluffychat/features/student_invitations/pending_claims_flow.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/network_svg.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

class CourseCodePage extends StatefulWidget {
  /// A code delivered by an inbound join link (the `addcourse` token's
  /// `private/<code>` leaf — see LegacyRedirects, #7524). Prefilled and
  /// submitted once, running the exact join a manual entry performs. The
  /// trigger is consumed when the submit COMPLETES (the coded URL is
  /// history-REPLACED with the manual `private` page), so back or refresh
  /// after the flow never re-fires it. Consuming it up front looked safer but
  /// remounted this page mid-join — the URL rewrite changes the panel's
  /// identity key — orphaning the post-join navigation and stranding the user
  /// on the join page as a secret member of the course (#7579). A refresh
  /// MID-join re-fires harmlessly: the knock+join are idempotent server-side.
  final String? initialCode;
  final Widget closeButton;

  const CourseCodePage({
    super.key,
    this.initialCode,
    required this.closeButton,
  });

  /// Whether a change of [initialCode] (from [previous] to [next] — null for
  /// a fresh mount) should trigger the one-shot prefill + submit. Fires only
  /// for a NEW non-empty code: the null the URL-consuming replace delivers,
  /// and a rebuild carrying the same code, must not re-fire. Pure —
  /// unit-tested (course_code_auto_submit_test.dart).
  static bool shouldAutoSubmit(String? previous, String? next) {
    final code = next?.trim();
    if (code == null || code.isEmpty) return false;
    return previous?.trim() != code;
  }

  /// Whether the code join may run. A seat invitation link opens its
  /// invitation first: a Protected course asks an existing account before it
  /// manages it, and the code join would make the account managed without
  /// asking (managed-accounts.instructions.md). False when the student did
  /// not consent.
  static Future<bool> mayJoinByCode({
    required bool inbound,
    required Future<bool> Function() openInvitation,
  }) async {
    if (!inbound || !PendingClaimsFlow.hasPendingClaim) return true;
    return openInvitation();
  }

  @override
  State<CourseCodePage> createState() => CourseCodePageState();
}

class CourseCodePageState extends State<CourseCodePage> {
  final TextEditingController _codeController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _codeController.addListener(() => setState(() {}));
    if (CourseCodePage.shouldAutoSubmit(null, widget.initialCode)) {
      _autoSubmit();
    }
  }

  @override
  void didUpdateWidget(covariant CourseCodePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A new code arriving while the page is already mounted (an in-app deep
    // link changing only the token param) must prefill and submit too —
    // initState won't re-run for a param-only change.
    if (CourseCodePage.shouldAutoSubmit(
      oldWidget.initialCode,
      widget.initialCode,
    )) {
      _autoSubmit();
    }
  }

  /// One-shot inbound-code submit; the trigger is consumed at completion
  /// (see [CourseCodePage.initialCode]).
  void _autoSubmit() {
    _codeController.text = widget.initialCode!.trim();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _submit(consumeInboundCode: true);
    });
  }

  /// History-replace the inbound-coded URL with the manual `private` page so
  /// back/refresh never re-fire the join. Rewriting this panel's own URL
  /// changes its identity key and remounts it, so any follow-up navigation
  /// must happen in the SAME tick (#7579).
  void _consumeInboundCode() {
    context.replace(
      WorkspaceNav.openAddCoursePage(
        GoRouterState.of(context).uri,
        AddCourseSubpageEnum.private,
      ),
    );
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  String get _code => _codeController.text.trim();

  Future<void> _submit({bool consumeInboundCode = false}) async {
    if (_code.isEmpty) {
      return;
    }

    final client = Matrix.of(context).client;
    final mayJoin = await CourseCodePage.mayJoinByCode(
      inbound: consumeInboundCode,
      openInvitation: pendingClaimsFlowFor(context, client).consumeInvitation,
    );
    if (!mounted) return;
    if (!mayJoin) {
      // Consume, then hop, in one tick (#7579).
      _consumeInboundCode();
      context.go(WorkspaceNav.clearAll());
      return;
    }
    final result = await SpaceCodeController.joinSpaceWithCode(
      _code,
      context: context,
      client: client,
    );
    if (!mounted) return;

    final joinResp = result.result;
    if (joinResp == null) {
      // Failed join (error already surfaced by the loading dialog): consume
      // the trigger so a refresh lands on the manual page, not a re-fire.
      if (consumeInboundCode) _consumeInboundCode();
      return;
    }

    final target = await SpaceCodeController.resolveJoinedTarget(
      context,
      client,
      joinResp,
    );
    if (!mounted) return;
    // Consume, then hop, in one tick: the consume's rebuild remounts this
    // page, so a navigation scheduled any later would be orphaned (#7579).
    if (consumeInboundCode) _consumeInboundCode();
    if (target != null) {
      SpaceCodeController.goToJoinedTarget(context, target);
    }
  }

  /// Whether this mount is an inbound-link join in flight: the code rides the
  /// URL until the one-shot submit consumes it, so while it is present the
  /// page shows a neutral joining state instead of flashing the manual entry
  /// form on its way to the course. A failed join consumes the code (the
  /// history replace), which remounts this page code-less — the manual form,
  /// with the error dialog already up.
  bool get _isInboundJoin => widget.initialCode?.trim().isNotEmpty ?? false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_isInboundJoin) {
      return Semantics(
        container: true,
        child: Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 16.0,
              children: [
                const CircularProgressIndicator.adaptive(),
                Text(
                  L10n.of(context).loadingPleaseWait,
                  style: theme.textTheme.titleMedium,
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Semantics(
      label: L10n.of(context).pageLabel(L10n.of(context).joinWithCode),
      container: true,
      child: Scaffold(
        appBar: AppBar(
          // world_v2: back returns to the Add-course hub, close to the map.
          leading: widget.closeButton,
          title: ExcludeSemantics(
            child: Text(
              L10n.of(context).joinWithCode,
              style: FluffyThemes.isColumnMode(context)
                  ? theme.textTheme.titleLarge
                  : theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
            ),
          ),
          centerTitle: false,
          titleSpacing: 0,
          actions: [
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: L10n.of(context).close,
              onPressed: () => context.go('/'),
            ),
          ],
        ),
        body: Semantics(
          label: L10n.of(context).formLabel(L10n.of(context).joinWithCode),
          container: true,
          child: SingleChildScrollView(
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12.0),
                child: Column(
                  spacing: 36.0,
                  children: [
                    FocusTraversalGroup(
                      policy: OrderedTraversalPolicy(),
                      child: Column(
                        spacing: 16.0,
                        children: [
                          TextFormField(
                            controller: _codeController,
                            decoration: InputDecoration(
                              hintText: L10n.of(context).courseCodeHint,
                              prefixIcon: Icon(Icons.key_outlined),
                            ),
                            onFieldSubmitted: (_) => _submit(),
                          ),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.tonalIcon(
                              onPressed: _code.isNotEmpty ? _submit : null,
                              label: Text(L10n.of(context).submit),
                              style: FilledButton.styleFrom(
                                backgroundColor: theme.colorScheme.primary,
                                foregroundColor: theme.colorScheme.onPrimary,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14.0,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10.0),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    ExcludeSemantics(
                      child: NetworkSvg(
                        svgUrl:
                            "${AppConfig.assetsBaseURL}/${SpaceConstants.mapUnlockFileName}",
                        width: 120.0,
                        height: 120.0,
                        colorFilter: ColorFilter.mode(
                          theme.colorScheme.onSurface,
                          BlendMode.srcIn,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
