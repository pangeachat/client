import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/world/world_map_ranking.dart';
import 'package:fluffychat/routes/world/world_map_view.dart';

void main() {
  // A large-card footprint for these tests, which inject it: the app's card box
  // is its own (PinTier.large). The card sits ABOVE its pin (flutter_map's
  // Alignment.topCenter): the point is the card's bottom-center, so a card at
  // (x, y) occupies x[x-130, x+130], y[y-184, y]. Baseline y=300 clears the top.
  const card = Size(260, 184);
  // An 800x600 map viewport with nothing docked over it.
  const viewport = Rect.fromLTWH(0, 0, 800, 600);
  // A placed card's footprint at pin point (x, y), the obstacle the mid pass
  // keeps clear of: x[x-130, x+130], y[y-184, y].
  Rect cardAt(Offset o) => Rect.fromLTWH(
    o.dx - card.width / 2,
    o.dy - card.height,
    card.width,
    card.height,
  );

  PlacementResult place({
    required Map<String, Offset?> offsets,
    List<String>? ordered,
    String? focusedId,
    Rect safeArea = viewport,
    List<Rect> obstacleRects = const [],
    int largeBudget = 3,
    int midBudget = 10,
    Set<String> dismissedIds = const {},
    // Defaults to "everyone eligible" so the fit/overlap/focus/dismissal tests
    // below (which aren't testing state gating) are unaffected by the
    // large-tier hard gate; tests of the gate itself pass a narrower set.
    Set<String>? largeEligibleIds,
    Set<String> liveSessionIds = const {},
  }) => placeLargeCards(
    orderedCandidates: ordered ?? offsets.keys.toList(),
    focusedId: focusedId,
    screenOffsetOf: (id) => offsets[id],
    cardSize: card,
    safeArea: safeArea,
    obstacleRects: obstacleRects,
    largeBudget: largeBudget,
    midBudget: midBudget,
    dismissedIds: dismissedIds,
    largeEligibleIds: largeEligibleIds ?? offsets.keys.toSet(),
    liveSessionIds: liveSessionIds,
  );

  // The mid teardrop footprint: head 44 wide, point 10 tall, anchored tip at
  // the offset, box extending UP — a pin at (x, y) occupies x[x-22, x+22],
  // y[y-54, y]. Heads 44px wide, so centres <44px apart horizontally overlap.
  MidPlacementResult placeMid({
    required Map<String, Offset?> offsets,
    List<String>? ordered,
    String? focusedId,
    Rect safeArea = viewport,
    int midBudget = 10,
    List<Rect> obstacleRects = const [],
  }) => placeMidPins(
    orderedCandidates: ordered ?? offsets.keys.toList(),
    focusedId: focusedId,
    screenOffsetOf: (id) => offsets[id],
    safeArea: safeArea,
    midBudget: midBudget,
    obstacleRects: obstacleRects,
  );

  group('placeLargeCards — fit and overlap', () {
    test('well-separated candidates both fit', () {
      final r = place(
        offsets: {'a': const Offset(200, 300), 'b': const Offset(600, 300)},
      );
      expect(r.largeIds, ['a', 'b']);
    });

    test('overlapping cards: the lower-scored yields its large slot', () {
      // a spans x[70,330]; b spans x[190,450] — they overlap.
      final r = place(
        offsets: {'a': const Offset(200, 300), 'b': const Offset(320, 300)},
      );
      expect(r.largeIds, ['a']);
    });

    test('emergent count: a crammed view drops below the budget', () {
      // a and b overlap; c is clear. Budget 3, but only a + c fit.
      final r = place(
        offsets: {
          'a': const Offset(200, 300),
          'b': const Offset(320, 300),
          'c': const Offset(600, 300),
        },
      );
      expect(r.largeIds, ['a', 'c']);
    });

    test('a card with no room at the right edge yields to its dot', () {
      // x[570,830] spills past the 800 right edge.
      final r = place(offsets: {'a': const Offset(700, 300)});
      expect(r.largeIds, isEmpty);
    });

    test('a card with no room at the top edge yields', () {
      // The card balloons up: y[-84,100] spills above the 0 top edge.
      final r = place(offsets: {'a': const Offset(200, 100)});
      expect(r.largeIds, isEmpty);
    });

    test('a pin near the bottom edge fits (its card extends up into view)', () {
      // y[396,580] — well inside the 600-tall viewport.
      final r = place(offsets: {'a': const Offset(200, 580)});
      expect(r.largeIds, ['a']);
    });

    test('a card under an open panel (inset safe area) yields', () {
      // A 300px-wide left panel; a's footprint x[190,450] crosses into it.
      final r = place(
        offsets: {'a': const Offset(320, 300)},
        safeArea: const Rect.fromLTRB(300, 0, 800, 600),
      );
      expect(r.largeIds, isEmpty);
    });

    // The collapsed course panel covers only its context bar's band, not the
    // column's full height (#9291): x[0,300] y[0,100] here.
    const courseBar = Rect.fromLTWH(0, 0, 300, 100);

    test('a card overlapping the course context bar yields', () {
      // a's footprint x[70,330] y[16,200] reaches up into the bar.
      final r = place(
        offsets: {'a': const Offset(200, 200)},
        obstacleRects: [courseBar],
      );
      expect(r.largeIds, isEmpty);
    });

    test('a card in the strip below the course context bar places', () {
      // a's footprint x[70,330] y[216,400] sits below the bar, in the column
      // strip an open panel would cover.
      final r = place(
        offsets: {'a': const Offset(200, 400)},
        obstacleRects: [courseBar],
      );
      expect(r.largeIds, ['a']);
    });

    test('an unprojectable candidate is skipped', () {
      final r = place(offsets: {'a': null, 'b': const Offset(600, 300)});
      expect(r.largeIds, ['b']);
    });

    test('a zero large budget places nothing', () {
      final r = place(
        offsets: {'a': const Offset(200, 300), 'b': const Offset(600, 300)},
        largeBudget: 0,
      );
      expect(r.largeIds, isEmpty);
    });
  });

  group('placeLargeCards — focused priority', () {
    test('a focused candidate is placed first; featured yields around it', () {
      // s spans x[70,330]; f overlaps it (x[170,430]); g is clear (x[470,730]).
      // Even though f outranks s in the ordered list, s (focused) claims its
      // footprint first, so f yields and g still fits.
      final r = place(
        offsets: {
          's': const Offset(200, 300),
          'f': const Offset(300, 300),
          'g': const Offset(600, 300),
        },
        ordered: ['f', 's', 'g'],
        focusedId: 's',
      );
      expect(r.largeIds, contains('s'));
      expect(r.largeIds, contains('g'));
      expect(r.largeIds, isNot(contains('f')));
    });

    test('a focused pin that is not a candidate is not forced large', () {
      // s projects on-screen but isn't in the ranked candidates this view, so it
      // stays a dot (with its focus ring) — focus does not force a card.
      final r = place(
        offsets: {'s': const Offset(200, 300), 'a': const Offset(600, 300)},
        ordered: ['a'],
        focusedId: 's',
      );
      expect(r.largeIds, ['a']);
    });

    test('a focused card that does not fit yields to its dot', () {
      // x[650,910] spills past the 800 right edge — focus no longer overrides
      // the fit test (there is no peek to keep on screen).
      final r = place(
        offsets: {'s': const Offset(780, 300)},
        ordered: ['s'],
        focusedId: 's',
      );
      expect(r.largeIds, isEmpty);
    });
  });

  group('placeLargeCards — X-dismissals (#7207)', () {
    test('a dismissed candidate never places large; the next back-fills', () {
      // a's and b's cards would overlap, so with a dismissed, b takes the slot
      // a blocked. b's card x[230,490] stays clear of a's pin, x[178,222]
      // y[246,304], whose spot a keeps.
      final r = place(
        offsets: {'a': const Offset(200, 300), 'b': const Offset(360, 250)},
        dismissedIds: {'a'},
      );
      expect(r.largeIds, ['b']);
    });

    test('a dismissed focused pin is not placed despite focused-first', () {
      // Dismissing a focused card also clears focus in the controller, but the
      // placement itself must hold the demotion even if focus lingers a frame.
      final r = place(
        offsets: {'s': const Offset(200, 300), 'a': const Offset(600, 300)},
        ordered: ['s', 'a'],
        focusedId: 's',
        dismissedIds: {'s'},
      );
      expect(r.largeIds, ['a']);
    });

    test('dismissing every candidate places nothing (all demote to dots)', () {
      final r = place(
        offsets: {'a': const Offset(200, 300), 'b': const Offset(600, 300)},
        dismissedIds: {'a', 'b'},
      );
      expect(r.largeIds, isEmpty);
    });
  });

  group(
    'placeLargeCards — respects the large-eligible set (completed excluded)',
    () {
      test('a non-eligible id is never placed large, however well it fits', () {
        // 'a' fits fine geometrically and is even first in ranked order, but it's
        // not in largeEligibleIds (e.g. a completed trail-star pin, the one state
        // the view leaves out) — it must never place large. 'b' is eligible and
        // back-fills the slot.
        final r = place(
          offsets: {'a': const Offset(200, 300), 'b': const Offset(600, 300)},
          largeEligibleIds: {'b'},
        );
        expect(r.largeIds, ['b']);
      });

      test('an empty eligible set places nothing regardless of fit/budget', () {
        final r = place(
          offsets: {'a': const Offset(200, 300), 'b': const Offset(600, 300)},
          largeBudget: 5,
          largeEligibleIds: const {},
        );
        expect(r.largeIds, isEmpty);
      });

      test(
        'a non-eligible focused pin is not placed despite focused-first',
        () {
          final r = place(
            offsets: {'s': const Offset(200, 300), 'a': const Offset(600, 300)},
            ordered: ['s', 'a'],
            focusedId: 's',
            largeEligibleIds: {'a'},
          );
          expect(r.largeIds, ['a']);
        },
      );
    },
  );

  group('placeLargeCards — live sessions left without a card keep their spot', () {
    // The open pin and a live session whose card does not fit draw as a
    // lighter pin, and no lower-ranked card may cover it where it shows: the
    // card that takes the slot must not bury the session that lost it
    // (#10319). a's card runs off the top edge (y[-54,130]), but its mid pin
    // x[178,222] y[76,130] fits. b's card x[120,380] y[96,280] would cover
    // that mid pin; c's card x[470,730] y[116,300] is clear of both.
    const a = Offset(200, 130);
    const b = Offset(250, 280);
    const c = Offset(600, 300);

    test(
      'a lower-ranked card over the session yields; one clear of it places',
      () {
        final r = place(
          offsets: {'a': a, 'b': b, 'c': c},
          liveSessionIds: {'a'},
        );
        expect(r.largeIds, ['c']);
      },
    );

    test('an activity that is not live keeps no spot', () {
      final r = place(offsets: {'a': a, 'b': b, 'c': c});
      expect(r.largeIds, ['b', 'c']);
    });

    test('the open pin keeps its spot though it is not live', () {
      final r = place(offsets: {'a': a, 'b': b, 'c': c}, focusedId: 'a');
      expect(r.largeIds, ['c']);
    });

    test('a session that would be a dot keeps no spot', () {
      // At (200, 40) a's mid pin, y[-14,40], runs off the top too, so a draws
      // as a dot, which b's card x[70,330] y[36,220] may cover.
      final r = place(
        offsets: {
          'a': const Offset(200, 40),
          'b': const Offset(200, 220),
          'c': c,
        },
        liveSessionIds: {'a'},
      );
      expect(r.largeIds, ['b', 'c']);
    });

    test('a session whose mid pin sits under a placed card keeps no spot', () {
      // p places x[70,330] y[116,300]. q's card overlaps it, and so does q's
      // mid pin x[298,342] y[246,300], so q keeps nothing, and r's card
      // x[335,595] y[216,400], clear of p's, places over q.
      final r = place(
        offsets: {
          'p': const Offset(200, 300),
          'q': const Offset(320, 300),
          'r': const Offset(465, 400),
        },
        liveSessionIds: {'q'},
      );
      expect(r.largeIds, ['p', 'r']);
    });

    test('a session passed over for overlapping a card keeps the spot its mid '
        'pin shows at', () {
      // p places x[70,330] y[116,300]. q's card x[230,490] y[266,450] overlaps
      // it, but q's mid pin x[338,382] y[396,450] is clear of it, so q keeps
      // that spot, and r's card x[370,630] y[376,560] yields.
      const offsets = {
        'p': Offset(200, 300),
        'q': Offset(360, 450),
        'r': Offset(500, 560),
      };
      expect(place(offsets: offsets, liveSessionIds: {'q'}).largeIds, ['p']);
      expect(place(offsets: offsets).largeIds, ['p', 'r']);
    });

    test(
      'a session whose mid pin sits on a spot already kept keeps no spot',
      () {
        // Both cards run off the top. a keeps x[178,222] y[46,100]; b's mid pin
        // x[208,252] y[46,100] sits on it, so b keeps nothing, and r's card
        // x[223,483] y[96,280], clear of a's spot, places over b.
        final r = place(
          offsets: {
            'a': const Offset(200, 100),
            'b': const Offset(230, 100),
            'r': const Offset(353, 280),
          },
          liveSessionIds: {'a', 'b'},
        );
        expect(r.largeIds, ['r']);
      },
    );

    test('the session that lost its card then takes its mid spot', () {
      // a keeps its spot, so b yields and c places. The mid pass then places
      // a and b, both clear of c's card.
      const offsets = {'a': a, 'b': b, 'c': c};
      final large = place(offsets: offsets, liveSessionIds: {'a'}).largeIds;
      expect(large, ['c']);
      final mid = placeMid(
        offsets: offsets,
        ordered: [
          for (final id in offsets.keys)
            if (!large.contains(id)) id,
        ],
        obstacleRects: [for (final id in large) cardAt(offsets[id]!)],
      );
      expect(mid.midIds, {'a', 'b'});
    });

    test('a closed session keeps its spot; a closed activity keeps none', () {
      const offsets = {'a': a, 'b': b, 'c': c};
      expect(
        place(
          offsets: offsets,
          dismissedIds: {'a'},
          liveSessionIds: {'a'},
        ).largeIds,
        ['c'],
      );
      expect(place(offsets: offsets, dismissedIds: {'a'}).largeIds, ['b', 'c']);
    });

    // A finished pin draws as a 30px star centred on its point: at (200, 300),
    // x[185,215] y[285,315].
    const pin = Offset(200, 300);

    test('the open pin keeps its spot even when it cannot be a card', () {
      // s is finished, so it draws as its star. b's card x[70,330] y[310,494]
      // would cover the star's bottom, though b outranks s.
      final r = place(
        offsets: {'s': pin, 'b': const Offset(200, 494), 'c': c},
        ordered: ['b', 's', 'c'],
        focusedId: 's',
        largeEligibleIds: {'b', 'c'},
      );
      expect(r.largeIds, ['c']);
    });

    test('a finished pin that is not open keeps no spot', () {
      // Finished work never takes the next thing's place, so b's card
      // x[120,380] y[116,300] may cover f's star.
      final r = place(
        offsets: {'f': pin, 'b': const Offset(250, 300), 'c': c},
        largeEligibleIds: {'b', 'c'},
      );
      expect(r.largeIds, ['b', 'c']);
    });

    test('a session whose mid pin sits under a control keeps no spot', () {
      // a's mid pin x[178,222] y[76,130] sits under the control x[170,230]
      // y[70,90], so a draws as a dot, which b's card, clear of the control,
      // may cover.
      final r = place(
        offsets: {'a': a, 'b': b, 'c': c},
        liveSessionIds: {'a'},
        obstacleRects: [const Rect.fromLTWH(170, 70, 60, 20)],
      );
      expect(r.largeIds, ['b', 'c']);
    });

    test('a session whose mid spot a pin ahead may take keeps no spot', () {
      // Both cards run off the top. p is not live, and the mid pass reaches it
      // first: its mid pin x[178,222] y[46,100] fits, and q's x[208,252]
      // y[46,100] sits on it, so q would be a dot and keeps nothing. r's card
      // x[223,483] y[96,280] places over q.
      expect(
        place(
          offsets: {
            'p': const Offset(200, 100),
            'q': const Offset(230, 100),
            'r': const Offset(353, 280),
          },
          liveSessionIds: {'q'},
        ).largeIds,
        ['r'],
      );
      // With no pin ahead, q keeps that spot and r yields.
      expect(
        place(
          offsets: {'q': const Offset(230, 100), 'r': const Offset(353, 280)},
          liveSessionIds: {'q'},
        ).largeIds,
        isEmpty,
      );
    });

    test(
      'a session keeps no spot when the pins ahead may fill the mid pins',
      () {
        // p's and q's cards run off the top. p's mid pin x[628,672] y[46,100]
        // fits, and the mid pass reaches it first. With one mid pin to place, q
        // would be a dot and keeps nothing, so r's card x[223,483] y[96,280]
        // places over q's mid pin x[208,252] y[46,100]. With two, q keeps it.
        const offsets = {
          'p': Offset(650, 100),
          'q': Offset(230, 100),
          'r': Offset(353, 280),
        };
        expect(
          place(offsets: offsets, liveSessionIds: {'q'}, midBudget: 1).largeIds,
          ['r'],
        );
        expect(
          place(offsets: offsets, liveSessionIds: {'q'}, midBudget: 2).largeIds,
          isEmpty,
        );
      },
    );

    test('a spot already kept takes a mid pin from the budget', () {
      // q1's and q2's cards run off the top. q1 keeps its mid pin x[628,672]
      // y[46,100]. With one mid pin to place, q1 takes it, so q2 would be a
      // dot and keeps nothing, and r's card x[223,483] y[96,280] places over
      // q2's mid pin x[208,252] y[46,100]. With two, q2 keeps it too.
      const offsets = {
        'q1': Offset(650, 100),
        'q2': Offset(230, 100),
        'r': Offset(353, 280),
      };
      expect(
        place(
          offsets: offsets,
          liveSessionIds: {'q1', 'q2'},
          midBudget: 1,
        ).largeIds,
        ['r'],
      );
      expect(
        place(
          offsets: offsets,
          liveSessionIds: {'q1', 'q2'},
          midBudget: 2,
        ).largeIds,
        isEmpty,
      );
    });

    test('a pin ahead whose mid pin cannot show leaves the session its spot', () {
      // In each case p is not live, its card does not fit, and its mid pin
      // cannot show, so the mid pass will place q, whose mid pin overlaps p's.
      // q keeps its spot, and r's card yields.
      //
      // Under a placed card: x places x[270,530] y[116,300], which covers p's
      // mid pin x[518,562] y[96,150]. q's x[548,592] y[96,150] is clear of it,
      // and r's card x[535,795] y[116,300] would cover q's.
      expect(
        place(
          offsets: {
            'x': const Offset(400, 300),
            'p': const Offset(540, 150),
            'q': const Offset(570, 150),
            'r': const Offset(665, 300),
          },
          liveSessionIds: {'q'},
        ).largeIds,
        ['x'],
        reason: 'p sits under a card',
      );
      // Under a control in the same place.
      expect(
        place(
          offsets: {
            'p': const Offset(540, 150),
            'q': const Offset(570, 150),
            'r': const Offset(665, 300),
          },
          obstacleRects: [const Rect.fromLTRB(270, 116, 530, 300)],
          liveSessionIds: {'q'},
        ).largeIds,
        isEmpty,
        reason: 'p sits under a control',
      );
      // Off the map's right edge: p's mid pin x[768,812] runs past 800. q's
      // x[738,782] y[96,150] fits, and r's card x[530,790] y[66,250] would
      // cover it.
      expect(
        place(
          offsets: {
            'p': const Offset(790, 150),
            'q': const Offset(760, 150),
            'r': const Offset(660, 250),
          },
          liveSessionIds: {'q'},
        ).largeIds,
        isEmpty,
        reason: 'p runs off the map',
      );
    });
  });

  group('placeMidPins — overlap demotion', () {
    test('well-separated mid pins all place', () {
      final r = placeMid(
        offsets: {'a': const Offset(100, 300), 'b': const Offset(300, 300)},
      );
      expect(r.midIds, {'a', 'b'});
    });

    test('two overlapping mids: the higher-scored wins, the other demotes', () {
      // 20px apart horizontally → the 44px heads overlap.
      final r = placeMid(
        offsets: {'hi': const Offset(100, 300), 'lo': const Offset(120, 300)},
        ordered: ['hi', 'lo'], // 'hi' ranks first
      );
      expect(r.midIds, {'hi'});
    });

    test('a mid pin under a placed large card is demoted', () {
      final r = placeMid(
        offsets: {'under': const Offset(200, 300)},
        obstacleRects: [cardAt(const Offset(200, 300))],
      );
      expect(r.midIds, isEmpty);
    });

    test('a mid pin clear of the card keeps its tier', () {
      final r = placeMid(
        offsets: {'clear': const Offset(600, 300)},
        obstacleRects: [cardAt(const Offset(200, 300))],
      );
      expect(r.midIds, {'clear'});
    });

    test('a focused mid is placed first and keeps its spot over a '
        'higher-scored overlapping peer', () {
      final r = placeMid(
        offsets: {'hi': const Offset(100, 300), 'f': const Offset(115, 300)},
        ordered: ['hi', 'f'], // 'hi' scores higher, but 'f' is focused
        focusedId: 'f',
      );
      expect(r.midIds, {'f'});
    });

    test('the mid budget bounds the placed count', () {
      final r = placeMid(
        offsets: {
          'a': const Offset(100, 300),
          'b': const Offset(300, 300),
          'c': const Offset(500, 300),
        },
        midBudget: 2,
      );
      expect(r.midIds.length, 2);
    });

    test('a candidate off the projection is skipped, not blocking others', () {
      final r = placeMid(
        offsets: {'gone': null, 'here': const Offset(300, 300)},
      );
      expect(r.midIds, {'here'});
    });
  });

  // #10319: a mid pin keeps to the screen and clear of the map's own controls,
  // as a card does.
  group('placeMidPins — fit and controls', () {
    test('a mid pin whose head runs off the top edge is demoted', () {
      // The head balloons up from the tip: y[-14,40] spills above the 0 edge.
      final r = placeMid(offsets: {'a': const Offset(100, 40)});
      expect(r.midIds, isEmpty);
    });

    test('a mid pin whose head runs off the left edge is demoted', () {
      // x[-12,32] spills past the 0 left edge.
      final r = placeMid(offsets: {'a': const Offset(10, 300)});
      expect(r.midIds, isEmpty);
    });

    test('a mid pin under an open panel (inset safe area) is demoted', () {
      // A 300px-wide left panel: 'under' spans x[288,332], 'beside' x[378,422].
      final r = placeMid(
        offsets: {
          'under': const Offset(310, 300),
          'beside': const Offset(400, 300),
        },
        safeArea: const Rect.fromLTRB(300, 0, 800, 600),
      );
      expect(r.midIds, {'beside'});
    });

    test('a mid pin under a control drawn over the map is demoted', () {
      // A top-right control x[600,800] y[0,120]: 'under' spans y[46,100],
      // 'below' y[246,300].
      final r = placeMid(
        offsets: {
          'under': const Offset(650, 100),
          'below': const Offset(650, 300),
        },
        obstacleRects: [const Rect.fromLTWH(600, 0, 200, 120)],
      );
      expect(r.midIds, {'below'});
    });

    test('a focused mid pin that does not fit is demoted too', () {
      final r = placeMid(offsets: {'f': const Offset(100, 40)}, focusedId: 'f');
      expect(r.midIds, isEmpty);
    });

    test('a demoted mid pin frees its slot for one that fits', () {
      final r = placeMid(
        offsets: {'hi': const Offset(100, 40), 'lo': const Offset(300, 300)},
        ordered: ['hi', 'lo'],
        midBudget: 1,
      );
      expect(r.midIds, {'lo'});
    });
  });

  // #10319: where cards and mid pins may sit. The shell measures the rail and
  // the panels from inside the device's safe area, so the device's own insets
  // (a notch, a home bar) come off on top of them.
  group('WorldMapView.pinSafeArea', () {
    const margin = WorldMapView.pinSafeAreaMargin;

    test('with no insets or overlays, the map less the margin', () {
      expect(
        WorldMapView.pinSafeArea(
          mapSize: const Size(400, 800),
          padding: EdgeInsets.zero,
          leftOverlayWidth: 0,
          rightOverlayWidth: 0,
        ),
        const Rect.fromLTRB(margin, margin, 400 - margin, 800 - margin),
      );
    });

    test("a phone's status bar and home bar come off the top and bottom", () {
      expect(
        WorldMapView.pinSafeArea(
          mapSize: const Size(390, 844),
          padding: const EdgeInsets.only(top: 59, bottom: 34),
          leftOverlayWidth: 0,
          rightOverlayWidth: 0,
        ),
        const Rect.fromLTRB(
          margin,
          59 + margin,
          390 - margin,
          844 - 34 - margin,
        ),
      );
    });

    test('side insets and the overlays inside them both come off', () {
      expect(
        WorldMapView.pinSafeArea(
          mapSize: const Size(1280, 600),
          padding: const EdgeInsets.only(left: 44, right: 44),
          leftOverlayWidth: 76,
          rightOverlayWidth: 400,
        ),
        const Rect.fromLTRB(
          44 + 76 + margin,
          margin,
          1280 - 44 - 400 - margin,
          600 - margin,
        ),
      );
    });
  });
}
