import 'dart:async';

import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/notifications/email_category.dart';
import 'package:fluffychat/features/notifications/email_preferences.dart';
import 'package:fluffychat/features/notifications/notifications_client_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import 'package:fluffychat/routes/onboarding/user_type_enum.dart';
import 'package:fluffychat/routes/settings/settings_notifications/email_category_copy_extension.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';

/// The Email part of Settings › Notifications: one switch per kind of email
/// and a pause for what Pangea sends by itself. Design:
/// engagement `notices.instructions.md`, The preference centre.
///
/// A state that could not be read shows no switches, so no kind of email
/// reads as on when it may be off.
///
/// An address the team has put on hold shows a warning but locks nothing:
/// missed-message email can still arrive after a complaint, and a second
/// address may be fine, so turning a kind off must always work.
class EmailPreferencesSection extends StatefulWidget {
  final Client client;

  const EmailPreferencesSection({required this.client, super.key});

  @override
  State<EmailPreferencesSection> createState() =>
      EmailPreferencesSectionState();
}

class EmailPreferencesSectionState extends State<EmailPreferencesSection> {
  /// What the switches show: the last state read, with each change not yet
  /// saved already applied, so a tap is answered at once
  /// (interaction-latency.instructions.md).
  EmailPreferences? _preferences;

  /// The last state the server gave, which a change is worked out from.
  EmailPreferences? _server;
  bool _loadFailed = false;

  /// Changes run one at a time in the order they were made.
  Future<void> _queue = Future.value();
  int _pending = 0;

  /// Counts the saves that timed out. A change queued before one is dropped.
  int _abandoned = 0;

  /// Only the newest read may be shown: a slow earlier one would bring back
  /// a state the person has since changed.
  int _loadCount = 0;

  /// Once listed, the teacher kinds stay for the life of the page, so a kind
  /// just turned on can be turned off again.
  bool _teacherKindsShown = false;

  /// The client's own request timeout is 30 minutes; a stalled request must
  /// not hold the section that long.
  static const _timeout = Duration(seconds: 30);

  /// A kind refused from an email's unsubscribe link while this page is open
  /// shows as off when the person comes back to the app.
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    _load();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// A read nobody asked for. If it fails the switches stay as they are, as
  /// long as they show a state that was read: a phone often resumes before
  /// its network is back.
  void _refresh() {
    if (_pending == 0 && _preferences != null) _load(keepOnFailure: true);
  }

  Future<void> _load({bool keepOnFailure = false}) async {
    final count = ++_loadCount;
    if (!keepOnFailure) setState(() => _loadFailed = false);
    try {
      final preferences = await widget.client.emailPreferences.timeoutNamed(
        _timeout,
        'email preferences load',
      );
      // A change made while this read ran is newer than its answer; that
      // change reads again when it is saved.
      if (!mounted || count != _loadCount || _pending > 0) return;
      setState(() {
        _server = preferences;
        _preferences = preferences;
        _loadFailed = false;
      });
    } catch (e, s) {
      // The read reports its own failure, but not this section's timeout.
      // Either way it becomes the "could not load" state.
      if (e is TimeoutException) ErrorHandler.logError(e: e, s: s, data: {});
      if (!mounted || count != _loadCount || _pending > 0) return;
      // A change that no read has confirmed must not stay on screen.
      if (keepOnFailure && identical(_preferences, _server)) return;
      setState(() {
        _server = null;
        _preferences = null;
        _loadFailed = true;
      });
    }
  }

  void _setCategory(EmailCategory category, bool enabled) => _change(
    (shown) => shown.withCategoryChosen(category, enabled),
    (server) => widget.client.setEmailCategoryEnabled(
      category,
      enabled,
      current: server,
    ),
    {'category': category.wireName, 'enabled': enabled},
  );

  void _setPaused(bool paused) => _change(
    (shown) => shown.withPaused(paused),
    (server) => widget.client.setEmailPaused(paused, current: server),
    {'paused': paused},
  );

  void _change(
    EmailPreferences Function(EmailPreferences shown) expected,
    Future<void> Function(EmailPreferences server) save,
    Map<String, Object> errorData,
  ) {
    final shown = _preferences;
    if (shown == null) return;
    setState(() {
      _preferences = expected(shown);
      _pending++;
    });
    final abandoned = _abandoned;
    _queue = _queue.then((_) => _save(save, errorData, abandoned));
  }

  /// Saves one change. When the last one is done the state is read again, so
  /// the switches end on what the server holds, whatever failed on the way.
  Future<void> _save(
    Future<void> Function(EmailPreferences server) save,
    Map<String, Object> errorData,
    int abandoned,
  ) async {
    final server = _server;
    // Queued before a save timed out: dropped with it. A change is still
    // saved after the page is left.
    if (abandoned != _abandoned || server == null) return;
    final saving = save(server);
    try {
      await saving.timeoutNamed(_timeout, 'email preferences save');
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: errorData);
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBarAnnounced(
          SnackBar(
            content: Text(e.toLocalizedString(context)),
            showCloseIcon: true,
          ),
          assertive: true,
        );
      }
      if (e is TimeoutException) {
        _abandon(saving);
        return;
      }
    }
    _pending--;
    if (!mounted || _pending > 0) return;
    setState(() {});
    // Not awaited: a change made while this read is out is saved at once.
    unawaited(_load());
  }

  /// A save that has not answered may yet be stored, so what the switches
  /// show is no longer known. The changes queued behind it are dropped, the
  /// section shows that it could not load, and the state is read again when
  /// the request ends.
  void _abandon(Future<void> saving) {
    _abandoned++;
    _pending = 0;
    _loadCount++;
    _server = null;
    _preferences = null;
    _loadFailed = true;
    if (mounted) setState(() {});
    // silent-ok: this save's failure was reported when it timed out.
    saving.then((_) {}, onError: (_) {}).whenComplete(() {
      if (mounted && _pending == 0) _load();
    });
  }

  void _openEmailAddresses() => context.go(
    WorkspaceNav.openSettings(
      GoRouterState.of(context).uri,
      page: 'security/3pid',
    ),
  );

  /// Teacher email also goes to a teacher with no course yet, and a kind
  /// already refused must be listed, since this is the only place to turn it
  /// back on.
  bool _showsTeacherKinds(EmailPreferences? preferences) =>
      widget.client.administersACourse ||
      widget.client.selfIdentifiedRole == UserType.teacher ||
      (preferences != null &&
          EmailCategory.inGroup(
            EmailCategoryGroup.teachers,
          ).any((category) => !preferences.isChosen(category)));

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final preferences = _preferences;
    _teacherKindsShown = _teacherKindsShown || _showsTeacherKinds(preferences);
    final groups = [
      EmailCategoryGroup.people,
      EmailCategoryGroup.pangea,
      if (_teacherKindsShown) EmailCategoryGroup.teachers,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          title: Text(
            l10n.email,
            style: TextStyle(
              color: theme.colorScheme.secondary,
              fontWeight: FontWeight.bold,
            ),
          ),
          subtitle: preferences != null && preferences.hasAddress
              ? Text(l10n.emailSentTo(preferences.addresses.join(', ')))
              : null,
        ),
        SizedBox(
          height: 4,
          child: _pending > 0
              ? LinearProgressIndicator(semanticsLabel: l10n.loadingPleaseWait)
              : null,
        ),
        if (_loadFailed)
          _EmailNotice(
            title: l10n.emailLoadErrorTitle,
            body: l10n.emailLoadErrorBody,
            action: l10n.tryAgain,
            onAction: _load,
          )
        else if (preferences == null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: CircularProgressIndicator.adaptive(
                semanticsLabel: l10n.loadingPleaseWait,
              ),
            ),
          )
        else if (!preferences.hasAddress)
          _EmailNotice(
            title: l10n.emailNoAddressTitle,
            body: l10n.emailNoAddressBody,
            action: l10n.emailAddAddress,
            onAction: _openEmailAddresses,
          )
        else ...[
          if (preferences.undeliverable)
            _EmailNotice(
              title: l10n.emailUndeliverableTitle,
              body: l10n.emailUndeliverableBody,
              action: l10n.emailChangeAddress,
              onAction: _openEmailAddresses,
              isWarning: true,
            ),
          for (final group in groups) ...[
            ListTile(
              dense: true,
              title: Text(
                group.title(l10n),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            if (group == EmailCategoryGroup.pangea)
              SwitchListTile.adaptive(
                title: Text(l10n.emailPauseAllTitle),
                subtitle: Text(l10n.emailPauseAllDesc),
                value: preferences.paused,
                onChanged: _setPaused,
              ),
            for (final category in EmailCategory.inGroup(group))
              SwitchListTile.adaptive(
                title: Text(category.title(l10n)),
                subtitle: Text(
                  preferences.paused && category.coveredByPause
                      ? l10n.emailNotSentWhilePaused
                      : category.description(l10n),
                ),
                value: preferences.isSent(category),
                onChanged: preferences.paused && category.coveredByPause
                    ? null
                    : (enabled) => _setCategory(category, enabled),
              ),
          ],
          ListTile(subtitle: Text(l10n.emailAccountAlwaysSent)),
        ],
      ],
    );
  }
}

class _EmailNotice extends StatelessWidget {
  final String title;
  final String body;
  final String action;
  final VoidCallback onAction;
  final bool isWarning;

  const _EmailNotice({
    required this.title,
    required this.body,
    required this.action,
    required this.onAction,
    this.isWarning = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground = isWarning
        ? scheme.onErrorContainer
        : scheme.onSecondaryContainer;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Material(
          color: isWarning ? scheme.errorContainer : scheme.secondaryContainer,
          borderRadius: BorderRadius.circular(AppConfig.borderRadius),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Text(
                  title,
                  style: Theme.of(
                    context,
                  ).textTheme.titleMedium?.copyWith(color: foreground),
                ),
                Text(body, style: TextStyle(color: foreground)),
                FilledButton(onPressed: onAction, child: Text(action)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
