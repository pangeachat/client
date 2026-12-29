import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/morphs/default_grammar_constructs_response.dart';
import 'package:fluffychat/pangea/morphs/grammar_construct_example.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_response.dart';
import 'package:fluffychat/pangea/morphs/morph_features_and_tags.dart';

/// #10337 — the grammar card's example sentence carries the language it is
/// written in, so a screen reader reads it in that language's voice
/// (WCAG 3.1.2), and it is one piece of text.

/// Every node in the tree as (label, locale).
List<(String, Locale?)> _nodes(WidgetTester tester) {
  final out = <(String, Locale?)>[];
  void visit(SemanticsNode node) {
    final data = node.getSemanticsData();
    out.add((data.label, data.locale));
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  visit(
    tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!,
  );
  return out;
}

const _title = 'Noun';
const _sentence = '学生来了。';

GrammarTag _tag(String? langCode) => GrammarTag(
  exampleLangCode: langCode,
  value: 'NOUN',
  description: 'A person, place or thing.',
  display: true,
  example: '**学生**来了。',
  sequencePosition: 1.5,
  title: _title,
);

void main() {
  Future<void> pump(WidgetTester tester, String? langCode) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            const Text(_title),
            GrammarConstructExample(tag: _tag(langCode)),
          ],
        ),
      ),
    ),
  );

  testWidgets('the sentence is one node in its language, and the title beside '
      'it is not', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, 'zh-CN');

    final nodes = _nodes(tester);
    expect(
      nodes.where((n) => n.$1.contains('学生') || n.$1.contains('来了')),
      [(_sentence, const Locale('zh'))],
      reason:
          'the sentence must be one node with no line break between the '
          'bolded word and the rest',
    );
    expect(
      nodes.singleWhere((n) => n.$1 == _title).$2,
      isNull,
      reason: 'the language must not reach the card\'s own copy',
    );
    semantics.dispose();
  });

  testWidgets('the sentence node has nothing inside it', (tester) async {
    // The web engine writes a name into the page only for a node with no
    // children; any other name becomes an aria-label, which VoiceOver reads in
    // its default voice.
    final semantics = tester.ensureSemantics();
    await pump(tester, 'zh');

    final node = tester.getSemantics(find.bySemanticsLabel(_sentence));
    expect(node.childrenCount, 0);
    semantics.dispose();
  });

  testWidgets('an unknown language leaves the sentence unmarked', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    for (final langCode in [null, '', 'unk']) {
      await pump(tester, langCode);
      final nodes = _nodes(tester);
      expect(
        nodes.where((n) => n.$2 != null),
        isEmpty,
        reason: '"$langCode" must not be guessed',
      );
      expect(nodes.where((n) => n.$1 == _sentence), hasLength(1));
    }
    semantics.dispose();
  });

  group('a tag carries the language of its example', () {
    Map<String, dynamic> fetched(String example) => {
      "user_l1": "es",
      "source_l1": "en",
      "target_language": "zh",
      "features": [
        {
          "feature": "pos",
          "feature_title": "Part of speech",
          "values": [
            {
              "value": "NOUN",
              "display": true,
              "example": example,
              "sequence_position": 1.5,
              "title": "Noun",
              "description": "",
            },
          ],
        },
      ],
    };

    setUp(MorphFeaturesAndTags.clearLookupCache);

    test('fetched labels: the language they were built for', () {
      final morphs = MorphFeaturesAndTags.fromGrammarConstructsResponse(
        response: GrammarConstructsResponse.fromJson(fetched('**学生**来了。')),
      );
      expect(morphs.getTag('pos', 'NOUN')!.exampleLangCode, 'zh');
    });

    test('built-in labels: English, whatever the target language, and still '
        'English once fetched labels replace them', () {
      final builtIn = MorphFeaturesAndTags.defaultFeaturesAndTags(
        targetLanguage: 'zh',
        userL1: 'es',
      ).getTag('pos', 'NOUN')!;
      expect(builtIn.exampleLangCode, 'en');

      // The tag lookup is remembered per language pair, so the built-in tag
      // can outlive the fetch. Its language must stay its own.
      final after = MorphFeaturesAndTags.fromGrammarConstructsResponse(
        response: GrammarConstructsResponse.fromJson(fetched('**学生**来了。')),
      ).getTag('pos', 'NOUN')!;
      expect((
        after.example,
        after.exampleLangCode,
      ), anyOf((builtIn.example, 'en'), ('**学生**来了。', 'zh')));
    });

    test('a copy keeps the language', () {
      final tag = _tag('zh').copyWith(title: 'Nom');
      expect(tag.exampleLangCode, 'zh');
    });

    test('built-in examples mark their word the way the card reads it', () {
      final examples = GrammarConstructsResponse.fromJson(
        defaultGrammarConstructsResponse,
      ).features.expand((f) => f.tags).map((t) => t.example);
      for (final example in examples) {
        expect(
          example.replaceAll('**', ''),
          isNot(contains('*')),
          reason: 'a lone asterisk is shown and read aloud: $example',
        );
      }
    });
  });
}
