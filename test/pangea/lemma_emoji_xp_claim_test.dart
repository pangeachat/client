import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/lemma_emoji_setter_mixin.dart';

/// The one-time emoji XP claim (#9005).
///
/// `alreadySet` stands in for [ConstructIdentifier.userSetEmoji], which is read
/// back from analytics room state and so still reads false for a second
/// selection made before the first write has synced. Every case below therefore
/// passes `alreadySet: false` — the bug is exactly the window in which the
/// durable record cannot yet say no.
void main() {
  ConstructIdentifier idFor(String lemma) => ConstructIdentifier(
    lemma: lemma,
    type: ConstructTypeEnum.vocab,
    category: 'noun',
  );

  bool claim(
    ConstructIdentifier id, {
    String accountId = '@alex:staging',
    String language = 'es',
    bool alreadySet = false,
  }) => LemmaEmojiSetter.claimEmojiXP(
    id,
    accountId: accountId,
    language: language,
    alreadySet: alreadySet,
  );

  test(
    'a second selection made before the first has synced does not award',
    () {
      final id = idFor('hablar');

      expect(claim(id), isTrue);
      expect(claim(id), isFalse);
      expect(claim(id), isFalse);
    },
  );

  test('a construct with an emoji already on it does not award', () {
    expect(claim(idFor('comer'), alreadySet: true), isFalse);
  });

  test('each construct is claimed on its own', () {
    expect(claim(idFor('beber')), isTrue);
    expect(claim(idFor('correr')), isTrue);
  });

  test('a claim does not carry across accounts or languages', () {
    final id = idFor('leer');

    expect(claim(id), isTrue);
    expect(claim(id, accountId: '@sam:staging'), isTrue);
    expect(claim(id, language: 'fr'), isTrue);
  });

  group('a practice pick', () {
    Future<({bool saved, bool earns})> pick(
      ConstructIdentifier id,
      Future<bool> Function() save, {
      bool alreadySet = false,
      Future<void> Function()? onSavedLate,
    }) => LemmaEmojiSetter.saveEmojiPick(
      id,
      accountId: '@alex:staging',
      language: 'es',
      alreadySet: alreadySet,
      save: save,
      onSavedLate: onSavedLate ?? () async => fail('was not late'),
    );
    test('that is saved earns once', () async {
      final id = idFor('cantar');
      expect(await pick(id, () async => true), (saved: true, earns: true));
      expect(await pick(id, () async => true), (saved: true, earns: false));
    });

    test('that is not saved earns nothing, and can earn later', () async {
      final id = idFor('bailar');
      for (final save in <Future<bool> Function()>[
        () async => false,
        () async => throw Exception('no room'),
      ]) {
        expect(await pick(id, save), (saved: false, earns: false));
      }
      expect(await pick(id, () async => true), (saved: true, earns: true));
    });

    for (final lands in [true, false]) {
      testWidgets(
        'that outlasts the wait ${lands ? 'earns if' : 'can earn again if not'} '
        'saved in the end',
        (tester) async {
          final id = idFor('late $lands');
          final save = Completer<bool>();
          var late = 0;
          ({bool saved, bool earns})? result;
          unawaited(
            pick(
              id,
              () => save.future,
              onSavedLate: () async => late++,
            ).then((r) => result = r),
          );
          await tester.pump(LemmaEmojiSetter.savePickLimit);
          expect(result, (saved: false, earns: false));
          // Undecided, so another pick must not earn as well.
          expect(claim(id), isFalse);

          save.complete(lands);
          await tester.pump();
          expect(late, lands ? 1 : 0);
          expect(claim(id), !lands);
        },
      );
    }

    for (final saved in [true, false]) {
      test(
        'that is ${saved ? 'saved keeps' : 'not saved gives'} the XP '
        '${saved ? 'from' : 'to'} a word card selection made meanwhile',
        () async {
          final id = idFor('meanwhile $saved');
          final save = Completer<bool>();
          final result = pick(id, () => save.future);
          var awards = 0;
          void select() => LemmaEmojiSetter.awardSelection(
            id,
            accountId: '@alex:staging',
            language: 'es',
            alreadySet: false,
            award: () => awards++,
          );
          select();
          select();
          expect(awards, 0);

          save.complete(saved);
          expect(await result, (saved: saved, earns: saved));
          expect(awards, saved ? 0 : 1);
          select();
          expect(awards, saved ? 0 : 1);
        },
      );
    }

    test('that is not saved leaves an earlier claim alone', () async {
      final id = idFor('nadar');
      expect(claim(id), isTrue);
      await pick(id, () async => false);
      expect(await pick(id, () async => true), (saved: true, earns: false));
    });
  });
}
