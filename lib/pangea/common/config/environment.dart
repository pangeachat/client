import 'package:flutter/foundation.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:get_storage/get_storage.dart';

import 'package:fluffychat/features/shared_signin/shared_signin.dart';
import 'package:fluffychat/pangea/common/constants/local.key.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

class Environment {
  /// The 8-character git commit SHA this build was compiled from, passed in by
  /// the build workflows as `--dart-define=BUILD_COMMIT_SHA=...`.
  ///
  /// This is the only part of the version display that identifies *what code*
  /// is running. Build numbers cannot: they are per-platform monotonic counters
  /// owned by the stores (or, on web, a clock), so they order builds without
  /// saying what is in one. See `ci.instructions.md`.
  ///
  /// Compile-time, so it must be `const` — a non-const read would always be
  /// empty. Empty on any locally-run build, which is not built from a pushed
  /// commit; the Settings tile omits it then.
  static const String buildCommitSha = String.fromEnvironment(
    "BUILD_COMMIT_SHA",
  );

  /// What a LOCAL build is, when [buildCommitSha] cannot say — passed in by
  /// the dev launcher as `--dart-define=LOCAL_BUILD_STAMP=...`. Typically a
  /// short SHA, a dirty marker, and the time the run was started.
  ///
  /// Deliberately a separate key rather than reusing [buildCommitSha]: that
  /// one being empty is how [sentryBuildTagsFor] tells a local build from a CI
  /// one, so filling it in locally would file every dev session under
  /// `build_channel: ci`.
  ///
  /// The problem it solves is narrow and real: on a local build the version
  /// tile could only show `<version>+<buildNumber>`, which is identical across
  /// every rebuild of the same checkout. Asking "is the thing I am looking at
  /// the code I just changed?" had no answer, and a whole debugging session
  /// went sideways on that question.
  static const String localBuildStamp = String.fromEnvironment(
    "LOCAL_BUILD_STAMP",
  );

  /// The build identifier to show and to paste into a bug report: the pushed
  /// commit when there is one, otherwise the local stamp. Empty when neither
  /// is set, in which case there is nothing honest to show.
  static String get buildIdentifier =>
      buildCommitSha.isNotEmpty ? buildCommitSha : localBuildStamp;

  static bool get itIsTime =>
      DateTime.utc(2023, 1, 25).isBefore(DateTime.now());

  static bool get isStagingEnvironment =>
      dotenv.env["ENVIRONMENT"] == "staging";

  static const String production = 'production';
  static const String staging = 'staging';

  /// The environment this build was made for, from its own `.env`. Push
  /// registration follows it even while switched: the push token belongs to
  /// the build's Firebase project.
  static String get buildEnvironment =>
      isStagingEnvironment ? staging : production;

  /// The environment the app talks to: the switched-to one, else the build's.
  static String get activeEnvironment =>
      appConfigOverride?.environment ?? buildEnvironment;

  /// The web app of the environment the switcher offers besides the build's
  /// own, from the build's `.env`; null when it names none, and then the
  /// switcher isn't offered (deployment.instructions.md § Environment
  /// switcher). `isInitialized` because widget tests build the login page
  /// without an env.
  static String? get environmentSwitcherUrl {
    if (!dotenv.isInitialized) return null;
    final url = dotenv.env['ENVIRONMENT_SWITCHER_URL']?.trim();
    return url == null || url.isEmpty ? null : url;
  }

  /// The environment the switcher offers besides the build's own.
  static String get otherEnvironment =>
      buildEnvironment == production ? staging : production;

  /// Whether the environment switcher points this build away from its own
  /// environment (deployment.instructions.md § Environment switcher).
  static bool get isSwitched => activeEnvironment != buildEnvironment;

  /// The Sentry-reportable environment for this build, per the allow-list in
  /// sentry.instructions.md (only `staging`/`production` are valid; anything
  /// else must not report).
  ///
  /// Deliberately NOT derived from [isStagingEnvironment]: the production
  /// `.env` secret never sets `ENVIRONMENT` at all, so that key can't
  /// positively identify production.
  ///
  /// Deliberately NOT derived from [userSearchDomain]: see the note on that
  /// getter. Replicates [AppConfig.defaultHomeserverUri]'s scheme-then-host
  /// parse of [synapseURL] locally to avoid importing `AppConfig` (which
  /// imports [Environment] and would cycle).
  static String? get sentryEnvironment {
    final url = synapseURL;
    final hasScheme = url.startsWith('http://') || url.startsWith('https://');
    final host = Uri.tryParse(
      hasScheme ? url : 'https://$url',
    )?.host.toLowerCase();
    if (host == null || host.isEmpty) return null;
    final normalized = host.startsWith('matrix.')
        ? host.substring('matrix.'.length)
        : host;
    switch (normalized) {
      case 'pangea.chat':
        return 'production';
      case 'staging.pangea.chat':
        return 'staging';
      default:
        return null;
    }
  }

  /// Tags saying WHICH BUILD produced a Sentry event, applied to every event
  /// by [ErrorHandler.applyBuildTags].
  ///
  /// The SDK's default release is
  /// `<package>@<pubspec version>+<build number>`, and pubspec's `+N` is
  /// hand-bumped, so every locally-built app reports one byte-identical
  /// release string for months and a local build is indistinguishable in
  /// Sentry from a deployed one (#8544). These are tags,
  /// not environments: the `production`/`staging` allow-list is untouched, and
  /// a build that cannot positively identify one still does not report at all
  /// (see [sentryEnvironment]).
  static Map<String, String> get sentryBuildTags =>
      sentryBuildTagsFor(buildCommitSha);

  /// [sentryBuildTags] for a build compiled from [commitSha], empty when the
  /// build has no pushed commit. Split out only so both channels are reachable
  /// from a test: [buildCommitSha] is a compile-time constant, so a test
  /// process cannot vary it.
  @visibleForTesting
  static Map<String, String> sentryBuildTagsFor(String commitSha) => {
    'build_channel': commitSha.isEmpty ? 'local' : 'ci',
    if (commitSha.isNotEmpty) 'build_commit': commitSha,
    // An override persists in local storage and outranks dotenv, so it
    // survives a pull and a rebuild: without this, "aimed at the production
    // homeserver" and "pointed at production once and never un-pointed" look
    // identical.
    'config_override': (appConfigOverride != null).toString(),
  };

  /// Force Flutter's accessibility semantics tree always-on (opt-in).
  ///
  /// Flutter keeps semantics off until an assistive tech is detected or the
  /// off-screen placeholder is activated. With this on, the tree is populated
  /// from startup, so automation and assistive tech can drive the
  /// canvas-rendered UI by role+name instead of screenshots. Off by default —
  /// it carries Flutter's semantics perf cost, so it is never enabled in
  /// production. See `playwright-testing.instructions.md`.
  static bool get enableSemantics => dotenv.env["ENABLE_SEMANTICS"] == "true";

  static String get frontendURL {
    return appConfigOverride?.frontendURL ??
        dotenv.env["FRONTEND_URL"] ??
        "Frontend URL NOT FOUND";
  }

  /// Stadia Maps API key for native builds only; see `MapTiles`. Web builds
  /// never carry it: Stadia authenticates web by domain, and the web `.env`
  /// is publicly served. `isInitialized` because widget tests build maps
  /// without loading an env.
  static String? get stadiaMapsApiKey =>
      dotenv.isInitialized ? dotenv.env["STADIA_MAPS_API_KEY"] : null;

  static String? get testUsername => dotenv.env["TEST_MATRIX_USERNAME"];

  static String? get testPassword => dotenv.env["TEST_MATRIX_PASSWORD"];

  /// The teacher dashboard this app shares sign-in with (admin-dash#235):
  /// `DASHBOARD_URL` when set, else the dashboard of a known homeserver, else
  /// null — the hand-off then never runs. A switched build takes the switched
  /// environment's values only, so the two environments never mix.
  static Uri? get dashboardUrl {
    final override = appConfigOverride;
    if (override != null) {
      return dashboardBase(
        override.dashboardUrl ?? _knownDashboards[override.synapseURL],
      );
    }
    if (!dotenv.isInitialized) return null;
    return dashboardBase(
      dotenv.env['DASHBOARD_URL'] ??
          _knownDashboards[dotenv.env['SYNAPSE_URL']],
    );
  }

  static const _knownDashboards = {
    'matrix.staging.pangea.chat': 'https://admin.staging.pangea.chat',
    'matrix.pangea.chat': 'https://admin.pangea.chat',
  };

  static String get synapseURL {
    return appConfigOverride?.synapseURL ??
        dotenv.env['SYNAPSE_URL'] ??
        'Synapse Url not found';
  }

  /// The bare domain to complete a directory-search username into a full
  /// Matrix ID (`@user:<domain>` — see `UserSearchExtension.searchUser`).
  /// Single-purpose: NOT a general "which environment/host is this build"
  /// signal, because the `HOME_SERVER` override below is returned raw,
  /// unlike the scheme/`matrix.`-stripped `SYNAPSE_URL` fallback. Use
  /// [synapseURL] for that instead (see [sentryEnvironment]).
  static String get userSearchDomain {
    String? homeServerFromSynapseURL =
        appConfigOverride?.synapseURL ?? dotenv.env['SYNAPSE_URL'];
    if (homeServerFromSynapseURL != null) {
      if (homeServerFromSynapseURL.startsWith("http://")) {
        homeServerFromSynapseURL = homeServerFromSynapseURL.replaceFirst(
          "http://",
          "",
        );
      }
      if (homeServerFromSynapseURL.startsWith("https://")) {
        homeServerFromSynapseURL = homeServerFromSynapseURL.replaceFirst(
          "https://",
          "",
        );
      }
      if (homeServerFromSynapseURL.startsWith("matrix.")) {
        homeServerFromSynapseURL = homeServerFromSynapseURL.replaceFirst(
          "matrix.",
          "",
        );
      }
    }
    return appConfigOverride?.homeServer ??
        dotenv.env["HOME_SERVER"] ??
        homeServerFromSynapseURL ??
        'Home Server not found';
  }

  static String get choreoApi {
    final envEntry = appConfigOverride?.choreoApi ?? dotenv.env['CHOREO_API'];
    if (envEntry == null) {
      return "Not found";
    }
    if (envEntry.endsWith("/choreo")) {
      return envEntry.replaceAll("/choreo", "");
    }
    if (envEntry.endsWith("/choreo/")) {
      return envEntry.replaceAll("/choreo/", "");
    }
    return envEntry;
  }

  static String get cmsApi {
    final envEntry =
        dotenv.env['CMS_API'] ??
        appConfigOverride?.choreoApi ??
        dotenv.env['CHOREO_API'];
    if (envEntry == null) {
      return "Not found";
    }
    return envEntry;
  }

  /// Base URL of the teacher-BFF (admin-dash-api). Used only by the best-effort
  /// analytics dual-write (see [AnalyticsEventsRepo]); empty when unconfigured,
  /// in which case the dual-write is skipped. Trailing slash is trimmed so the
  /// caller can concatenate a leading-slash path safely.
  static String get teacherBffApi {
    final envEntry =
        appConfigOverride?.teacherBffApi ?? dotenv.env['TEACHER_BFF_API'];
    if (envEntry == null || envEntry.isEmpty) {
      return "";
    }
    return envEntry.endsWith("/")
        ? envEntry.substring(0, envEntry.length - 1)
        : envEntry;
  }

  /// Entering a closed city at a cost (org quests doc, "Progression"): the
  /// prompt that explains the cost and lets a learner travel ahead of the
  /// itinerary. Off by default: which resource it costs is still being
  /// decided (pangeachat/.github#780, open questions), so until then a closed
  /// Mission says it is not yet open and nothing is charged.
  static bool get travelCostEnabled =>
      dotenv.env["TRAVEL_COST_ENABLED"]?.toLowerCase() == 'true';

  /// Feature flag for the best-effort analytics dual-write to the teacher-BFF.
  /// Defaults to `false` so the behavior ships dark; the dual-write is also a
  /// no-op whenever [teacherBffApi] is empty, so both must be set for it to run.
  static bool get analyticsDualWriteEnabled {
    return appConfigOverride?.analyticsDualWriteEnabled ??
        (dotenv.env["ANALYTICS_DUAL_WRITE_ENABLED"]?.toLowerCase() == 'true');
  }

  /// Feature flag for the best-effort dosage signals (see [DosageSignalsRepo]).
  /// Defaults to `false` so the behavior ships dark. This is the third gate on
  /// top of [analyticsDualWriteEnabled] + [teacherBffApi]: dosage signals ride
  /// the same BFF door as the analytics dual-write, so all three must be set.
  static bool get dosageSignalsEnabled {
    return appConfigOverride?.dosageSignalsEnabled ??
        (dotenv.env["DOSAGE_SIGNALS_ENABLED"]?.toLowerCase() == 'true');
  }

  /// Capability gate for the client-reported voice-message durations that
  /// populate speaking (`voice_messages` on the audio-signals lane; see
  /// [DosageSignalsRepo] and admin-dash-api#150). Defaults to `false` so it
  /// ships dark, and it is deliberately SEPARATE from [dosageSignalsEnabled]:
  /// the audio lane is already live against servers that predate the
  /// `voice_messages` field, whose `extra="forbid"` ingest 422s an unknown key
  /// and takes the sibling playback + coverage lanes down with it. So this flag
  /// is turned on ONLY once every target server has shipped #150 — reversing the
  /// usual client-ahead-of-server hazard the sibling routes guard against.
  static bool get dosageVoiceMessagesEnabled {
    return appConfigOverride?.dosageVoiceMessagesEnabled ??
        (dotenv.env["DOSAGE_VOICE_MESSAGES_ENABLED"]?.toLowerCase() == 'true');
  }

  /// Feature flag for the voice-transcript tokenizer-decouple send path.
  /// Defaults to `false` so it ships dark: when OFF, `onVoiceMessageSend` uses
  /// today's blocking tokenized path byte-for-byte. When ON, the send awaits
  /// only the ASR transcript text (skip_tokenize), embeds it with
  /// `stt_tokens: []`, sends, and tokenizes + attaches + records analytics in
  /// the background. Gates the NEW SEND PATH only -- the token-aware read and
  /// the compatibility token-repair stay active for already-sent token-less
  /// messages regardless of this flag.
  static bool get voiceTranscriptDecoupleEnabled {
    return appConfigOverride?.voiceTranscriptDecoupleEnabled ??
        (dotenv.env["VOICE_TRANSCRIPT_DECOUPLE_ENABLED"]?.toLowerCase() ==
            'true');
  }

  /// Feature flag for the live streaming-STT capture path (Phase-2 pilot, D11).
  /// Defaults to `false` so it ships dark: when OFF, the recorder uses today's
  /// `AudioEncoder.wav` batch record-then-transcribe path byte-for-byte. When
  /// ON *and* the message language is in the evaluated streaming set, the
  /// recorder streams PCM16 to the relay for live partials, tees the same frames
  /// into a retained WAV, and renders the settling transcript. Any other case
  /// (flag off, batch-only language, streaming unavailable) falls back to
  /// today's path unchanged (see [StreamingSttGate]).
  static bool get liveStreamingSttEnabled {
    return appConfigOverride?.liveStreamingSttEnabled ??
        (dotenv.env["LIVE_STREAMING_STT_ENABLED"]?.toLowerCase() == 'true');
  }

  /// The recording-based call transcript. ON by default: at hangup each device
  /// transcribes its OWN uploaded call recording -- the same audio the merged
  /// playback is built from -- and publishes THOSE segments as its half.
  /// `CALL_RECORDING_TRANSCRIPT=false` is a kill switch, not a rollout gate: it
  /// falls back to the live 45-second chunk path byte-for-byte. Per-half fault
  /// tolerance is preserved: a device whose recording or transcription is
  /// missing falls back to its live-chunk half unchanged, so a call can carry
  /// one recording-based half and one live half.
  static bool get callRecordingTranscript =>
      // `dotenv.env` throws when no env has been loaded, which a unit test that
      // reaches this (a call service replaying a pending half) legitimately has
      // not. No env loaded means no app config at all, so the feature stays off
      // there -- guarded like `DosageMessageSignals` guards its own read. Any
      // loaded env is ON unless it explicitly says `false`.
      dotenv.isInitialized &&
      dotenv.env["CALL_RECORDING_TRANSCRIPT"]?.toLowerCase() != 'false';

  static String get pushGatewayUrl => isStagingEnvironment
      ? 'https://sygnal.staging.pangea.chat/_matrix/push/v1/notify'
      : 'https://sygnal.pangea.chat/_matrix/push/v1/notify';

  static String get sentryDsn {
    return dotenv.env["SENTRY_DSN"] ??
        'https://c2fd19ab2cdc4ebb939a32d01c0e9fa1@o225078.ingest.sentry.io/1376295';
  }

  static String? get googleAnalyticsFirebaseOptionsBase64 {
    return dotenv.env["GOOGLE_ANALYTICS_FIREBASE_OPTIONS_BASE64"];
  }

  static String get supportUserId {
    return synapseURL.contains('staging')
        ? '@support:staging.pangea.chat'
        : '@support:pangea.chat';
  }

  static String? get botName {
    return appConfigOverride?.botName ?? dotenv.env["BOT_NAME"];
  }

  static const String appConfigurationStorageName = 'env_override';

  /// Persists the switched-to environment. `main` awaits its `initStorage`
  /// before anything reads [appConfigOverride], or the first reads at launch
  /// (Sentry's environment among them) would see an unloaded, empty box.
  static final GetStorage appConfigurationStorage = GetStorage(
    appConfigurationStorageName,
  );

  static AppConfigOverride? get appConfigOverride {
    final entry = appConfigurationStorage.read(PLocalKey.appConfigOverride);
    if (entry == null) return null;
    try {
      return AppConfigOverride.fromJson(entry);
    } catch (e) {
      ErrorHandler.logError(e: e, s: StackTrace.current, data: entry);
      return null;
    }
  }

  static Future<void> setAppConfigOverride(AppConfigOverride? override) async {
    await appConfigurationStorage.write(
      PLocalKey.appConfigOverride,
      override?.toJson(),
    );
  }
}

class AppConfigOverride {
  final String? environment;
  final String? frontendURL;
  final String? synapseURL;
  final String? homeServer;
  final String? choreoApi;
  final String? teacherBffApi;
  final bool? analyticsDualWriteEnabled;
  final bool? dosageSignalsEnabled;
  final bool? dosageVoiceMessagesEnabled;
  final bool? voiceTranscriptDecoupleEnabled;
  final bool? liveStreamingSttEnabled;
  final String? botName;
  final String? dashboardUrl;

  const AppConfigOverride({
    this.environment,
    this.frontendURL,
    this.synapseURL,
    this.homeServer,
    this.choreoApi,
    this.teacherBffApi,
    this.analyticsDualWriteEnabled,
    this.dosageSignalsEnabled,
    this.dosageVoiceMessagesEnabled,
    this.voiceTranscriptDecoupleEnabled,
    this.liveStreamingSttEnabled,
    this.botName,
    this.dashboardUrl,
  });

  /// What an environment's `.env` must set for a switch to it: a value left
  /// out would fall back to the build's own environment and mix the two.
  static const List<String> requiredEnvFileKeys = [
    'FRONTEND_URL',
    'SYNAPSE_URL',
    'CHOREO_API',
    'TEACHER_BFF_API',
    'BOT_NAME',
  ];

  /// The switch to [environment], from that environment's own `.env`. Takes
  /// only what a switch covers: never `ENVIRONMENT` (push registration
  /// follows the build) or developer settings. A flag the file leaves out is
  /// off in that environment, so it is set off here rather than left to the
  /// build's own value.
  static AppConfigOverride fromEnvFile(
    String environment,
    Map<String, String> envFile,
  ) {
    final missing = requiredEnvFileKeys
        .where((key) => (envFile[key] ?? '').trim().isEmpty)
        .toList();
    if (missing.isNotEmpty) {
      throw IncompleteEnvironmentException(environment, missing);
    }
    bool flag(String key) => envFile[key]?.toLowerCase() == 'true';
    return AppConfigOverride(
      environment: environment,
      frontendURL: envFile['FRONTEND_URL'],
      synapseURL: envFile['SYNAPSE_URL'],
      homeServer: envFile['HOME_SERVER'],
      choreoApi: envFile['CHOREO_API'],
      teacherBffApi: envFile['TEACHER_BFF_API'],
      analyticsDualWriteEnabled: flag('ANALYTICS_DUAL_WRITE_ENABLED'),
      dosageSignalsEnabled: flag('DOSAGE_SIGNALS_ENABLED'),
      dosageVoiceMessagesEnabled: flag('DOSAGE_VOICE_MESSAGES_ENABLED'),
      voiceTranscriptDecoupleEnabled: flag('VOICE_TRANSCRIPT_DECOUPLE_ENABLED'),
      liveStreamingSttEnabled: flag('LIVE_STREAMING_STT_ENABLED'),
      botName: envFile['BOT_NAME'],
      dashboardUrl: envFile['DASHBOARD_URL'],
    );
  }

  static AppConfigOverride fromJson(Map<String, dynamic> json) {
    return AppConfigOverride(
      environment: json['environment'] as String?,
      frontendURL: json['frontendURL'] as String?,
      synapseURL: json['synapseURL'] as String?,
      homeServer: json['homeServer'] as String?,
      choreoApi: json['choreoApi'] as String?,
      teacherBffApi: json['teacherBffApi'] as String?,
      analyticsDualWriteEnabled: json['analyticsDualWriteEnabled'] as bool?,
      dosageSignalsEnabled: json['dosageSignalsEnabled'] as bool?,
      dosageVoiceMessagesEnabled: json['dosageVoiceMessagesEnabled'] as bool?,
      voiceTranscriptDecoupleEnabled:
          json['voiceTranscriptDecoupleEnabled'] as bool?,
      liveStreamingSttEnabled: json['liveStreamingSttEnabled'] as bool?,
      botName: json['botName'] as String?,
      dashboardUrl: json['dashboardUrl'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'environment': environment,
      'frontendURL': frontendURL,
      'synapseURL': synapseURL,
      'homeServer': homeServer,
      'choreoApi': choreoApi,
      'teacherBffApi': teacherBffApi,
      'analyticsDualWriteEnabled': analyticsDualWriteEnabled,
      'dosageSignalsEnabled': dosageSignalsEnabled,
      'dosageVoiceMessagesEnabled': dosageVoiceMessagesEnabled,
      'voiceTranscriptDecoupleEnabled': voiceTranscriptDecoupleEnabled,
      'liveStreamingSttEnabled': liveStreamingSttEnabled,
      'botName': botName,
      'dashboardUrl': dashboardUrl,
    };
  }

  @override
  int get hashCode {
    return environment.hashCode ^
        frontendURL.hashCode ^
        synapseURL.hashCode ^
        homeServer.hashCode ^
        choreoApi.hashCode ^
        teacherBffApi.hashCode ^
        analyticsDualWriteEnabled.hashCode ^
        dosageSignalsEnabled.hashCode ^
        dosageVoiceMessagesEnabled.hashCode ^
        voiceTranscriptDecoupleEnabled.hashCode ^
        liveStreamingSttEnabled.hashCode ^
        botName.hashCode ^
        dashboardUrl.hashCode;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! AppConfigOverride) return false;
    return environment == other.environment &&
        frontendURL == other.frontendURL &&
        synapseURL == other.synapseURL &&
        homeServer == other.homeServer &&
        choreoApi == other.choreoApi &&
        teacherBffApi == other.teacherBffApi &&
        analyticsDualWriteEnabled == other.analyticsDualWriteEnabled &&
        dosageSignalsEnabled == other.dosageSignalsEnabled &&
        dosageVoiceMessagesEnabled == other.dosageVoiceMessagesEnabled &&
        voiceTranscriptDecoupleEnabled ==
            other.voiceTranscriptDecoupleEnabled &&
        liveStreamingSttEnabled == other.liveStreamingSttEnabled &&
        botName == other.botName &&
        dashboardUrl == other.dashboardUrl;
  }
}

/// An environment's `.env` lacks values a switch to it needs.
class IncompleteEnvironmentException implements Exception {
  final String environment;
  final List<String> missingKeys;

  const IncompleteEnvironmentException(this.environment, this.missingKeys);

  @override
  String toString() =>
      'The $environment .env is missing ${missingKeys.join(', ')}';
}
