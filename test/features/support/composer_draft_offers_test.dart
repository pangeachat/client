import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/support/composer_draft_offers.dart';

void main() {
  const request = 'I would like to graduate from Spanish 2.';

  test('an offer is taken once, by its own chat', () {
    final offers = ComposerDraftOffers.instance;
    var told = 0;
    void listener() => told++;
    offers.addListener(listener);
    addTearDown(() => offers.removeListener(listener));

    offers.offer('!support:server', request);
    expect(told, 1);
    expect(offers.take('!other:server'), isNull);
    expect(offers.take('!support:server'), request);
    expect(offers.take('!support:server'), isNull);
  });

  group('merge', () {
    test('an empty message box takes the offer', () {
      expect(ComposerDraftOffers.merge('', request), request);
      expect(ComposerDraftOffers.merge('  \n', request), request);
    });

    test('what the learner already typed is kept', () {
      expect(
        ComposerDraftOffers.merge('My app is slow', request),
        'My app is slow\n$request',
      );
    });

    test('asking twice writes the request once', () {
      expect(ComposerDraftOffers.merge(request, request), request);
      const typed = 'Hi\n$request';
      expect(ComposerDraftOffers.merge(typed, request), typed);
    });

    test('a request for a course whose name only starts the same is added', () {
      // No closing punctuation, as in Thai: "Spanish 1" is inside "Spanish 10".
      const ten = 'I would like to graduate from Spanish 10';
      const one = 'I would like to graduate from Spanish 1';
      expect(ComposerDraftOffers.merge(ten, one), '$ten\n$one');
    });

    test('a request for a second course is added', () {
      const second = 'I would like to graduate from French 1.';
      expect(ComposerDraftOffers.merge(request, second), '$request\n$second');
    });
  });
}
