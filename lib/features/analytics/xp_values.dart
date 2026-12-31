import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';

// Every XP value the app has, and the only place it holds one (.github#1127).
// The dashboard and its server copy them from the file generated from here:
// after a change, regenerate test/pangea/analytics_parity/expected_results.json
// (generate_expected_results_test.dart).

/// The most XP one word or grammar form can earn; there it is a flower.
const int kXpForFlower = 100;

/// The XP at which a word or grammar form grows from a seed to a green.
const int kXpForGreens = 50;

/// What one fully earned activity goal pays in a session played on Easy, and
/// in any session made before goals paid by level. Lowered together with
/// [kDefaultXpToCompleteObjective] (#9601) to stay generally balanced.
const int kGoalXp = 50;

/// The XP one star stands for: a learner has one star on a Can-Do for each of
/// these in their best total on it, whatever number a course asks for (#10087).
const int kXpPerStar = 1000;

/// The XP a learner must earn under a Mission for it to count as complete
/// (#9420) when the course sets no override: the Standard preset. Lowered
/// together with [kGoalXp] (#9601) to stay generally balanced. The instructor
/// picks a preset or a custom value in the admin dashboard (org
/// admin-dash doc, "Teacher surfaces in the client").
const int kDefaultXpToCompleteObjective = 1000;

/// The XP a new course is created asking for on each Can-Do (admin-dash#569).
/// Saved on the course, so [kDefaultXpToCompleteObjective] still holds for
/// every course made before this that never set a number.
const int kNewCourseXpToCompleteObjective = 2000;

/// What one fully earned goal pays in a session started at [level] (#10231),
/// for the session to save.
int goalXpAt(PlayLevel level) => switch (level) {
  PlayLevel.easy => kGoalXp,
  PlayLevel.medium => 100,
  PlayLevel.hard => 150,
};

/// The XP one use of [type] pays, toward the learner's total and the word or
/// grammar form it is of. The most goes to words used without help and to
/// practice answered right; a wrong answer costs a little, to encourage care.
int xpForUse(ConstructUseTypeEnum type) {
  switch (type) {
    case ConstructUseTypeEnum.corPA:
    case ConstructUseTypeEnum.corWL:
    case ConstructUseTypeEnum.corM:
    case ConstructUseTypeEnum.corLM:
    case ConstructUseTypeEnum.corLA:
    case ConstructUseTypeEnum.corRA:
    case ConstructUseTypeEnum.corGC:
    case ConstructUseTypeEnum.corGE:
      return 5;

    case ConstructUseTypeEnum.pvm:
    case ConstructUseTypeEnum.pvc:
      return 4;

    case ConstructUseTypeEnum.wa:
    case ConstructUseTypeEnum.corHWL:
    case ConstructUseTypeEnum.em:
      return 3;

    case ConstructUseTypeEnum.corIGC:
    case ConstructUseTypeEnum.corL:
      return 2;

    case ConstructUseTypeEnum.click:
    case ConstructUseTypeEnum.corIt:
    case ConstructUseTypeEnum.corMM:
    case ConstructUseTypeEnum.bonus:
    case ConstructUseTypeEnum.sug:
      return 1;

    case ConstructUseTypeEnum.ignIt:
    case ConstructUseTypeEnum.ignIGC:
    case ConstructUseTypeEnum.ignPA:
    case ConstructUseTypeEnum.ignWL:
    case ConstructUseTypeEnum.ignHWL:
    case ConstructUseTypeEnum.ignL:
    case ConstructUseTypeEnum.ignM:
    case ConstructUseTypeEnum.ignMM:
    case ConstructUseTypeEnum.unk:
    case ConstructUseTypeEnum.nan:
    case ConstructUseTypeEnum.ga:
    case ConstructUseTypeEnum.ta:
    // Passive exposure. The learner did not ask for this audio and did not
    // answer anything, so paying XP for it would inflate every word they
    // happen to have heard.
    case ConstructUseTypeEnum.hrd:
    case ConstructUseTypeEnum.aud:
    // A read-aloud miss is as likely the recognizer's as the learner's, and
    // there is no guessing a read, so it costs nothing — unlike a wrong
    // multiple-choice pick (speaking-practice.instructions.md, "What
    // counts").
    case ConstructUseTypeEnum.incRA:
      return 0;

    case ConstructUseTypeEnum.incMM:
    case ConstructUseTypeEnum.incIt:
    case ConstructUseTypeEnum.incIGC:
    case ConstructUseTypeEnum.incM:
    case ConstructUseTypeEnum.incLM:
    case ConstructUseTypeEnum.incLA:
    case ConstructUseTypeEnum.incGC:
    case ConstructUseTypeEnum.incGE:
    case ConstructUseTypeEnum.incPA:
    case ConstructUseTypeEnum.incWL:
    case ConstructUseTypeEnum.incHWL:
    case ConstructUseTypeEnum.incL:
    // No more than a wrong guess, so asking for help is never the worse choice.
    case ConstructUseTypeEnum.hint:
      return -1;
  }
}

/// XP of a stored use that carries none. Only apps from before April 2025
/// wrote such uses, and these four wrong answers cost 2 then and until
/// #10060. Reading them at [xpForUse] would change XP already earned.
int xpForUnrecordedUse(ConstructUseTypeEnum type) => switch (type) {
  ConstructUseTypeEnum.incPA ||
  ConstructUseTypeEnum.incWL ||
  ConstructUseTypeEnum.incHWL ||
  ConstructUseTypeEnum.incL => -2,
  _ => xpForUse(type),
};
