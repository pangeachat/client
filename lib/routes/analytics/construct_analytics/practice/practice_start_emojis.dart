import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_start_icon_lines.dart';

/// The start page's emoji row: for each word, the emoji the learner gave it,
/// else the first in its dictionary entry, fetching the entries this device
/// has not saved (practice-exercises.instructions.md, "Start page"). Until
/// every fetch settles each word holds a slot, so the page does not jump;
/// then the words with no emoji, or one already shown, drop out.
class PracticeStartEmojis extends StatefulWidget {
  final List<ConstructIdentifier> words;

  /// Offline, only saved entries are used.
  final bool offline;

  /// The emoji already on this device for a word, and the fetch for a word
  /// that has none; both default to the real lookups.
  final String? Function(ConstructIdentifier word) savedEmojiOf;
  final Future<String?> Function(ConstructIdentifier word) fetchEmojiOf;

  const PracticeStartEmojis({
    required this.words,
    required this.offline,
    this.savedEmojiOf = _savedEmoji,
    this.fetchEmojiOf = _fetchEmoji,
    super.key,
  });

  static String? _savedEmoji(ConstructIdentifier word) =>
      word.userSetEmoji ?? word.dictionaryEmoji;

  /// The dictionary repo reports a failed fetch itself; the word then shows
  /// no emoji.
  static Future<String?> _fetchEmoji(ConstructIdentifier word) async =>
      (await word.getLemmaInfo(const {})).asValue?.value.emoji.firstOrNull;

  @override
  State<PracticeStartEmojis> createState() => _PracticeStartEmojisState();
}

class _PracticeStartEmojisState extends State<PracticeStartEmojis> {
  /// The word in each slot. A word that stays keeps its slot when the words
  /// change, so only the slots of those that left flip or fade.
  final List<ConstructIdentifier?> _slots = [];
  final Map<ConstructIdentifier, String?> _emojis = {};
  final Set<ConstructIdentifier> _fetching = {};

  /// Words already shown, or left out, with every fetch settled: a fetch for a
  /// newer word does not bring back a placeholder for them.
  final Set<ConstructIdentifier> _settled = {};

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(PracticeStartEmojis oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.words, widget.words) ||
        oldWidget.offline != widget.offline) {
      _resolve();
    }
  }

  bool get _waiting => widget.words.any(_fetching.contains);

  void _resolve() {
    final words = widget.words.toSet();
    final added = words.difference(_slots.toSet()).iterator;
    for (var i = 0; i < _slots.length; i++) {
      if (words.contains(_slots[i])) continue;
      _slots[i] = added.moveNext() ? added.current : null;
    }
    while (added.moveNext()) {
      _slots.add(added.current);
    }

    for (final word in words) {
      final saved = widget.savedEmojiOf(word);
      if (saved != null) _emojis[word] = saved;
      if (_emojis.containsKey(word) || widget.offline) continue;
      if (_fetching.add(word)) _fetch(word);
    }
    if (!_waiting) _settled.addAll(words);
  }

  Future<void> _fetch(ConstructIdentifier word) async {
    String? emoji;
    try {
      emoji = await widget.fetchEmojiOf(word);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
    if (!mounted) return;
    setState(() {
      _emojis[word] = emoji;
      _fetching.remove(word);
      if (!_waiting) _settled.addAll(widget.words);
    });
  }

  @override
  Widget build(BuildContext context) {
    // Each emoji shows once. Until every fetch settles, a new word with no
    // emoji yet, or one already shown, keeps a placeholder.
    final waiting = _waiting;
    final shown = <String>{};
    final slots = [
      for (final word in _slots)
        if (word == null)
          (emoji: null, placeholder: false)
        else if (_emojis[word] case final emoji? when shown.add(emoji))
          (emoji: emoji, placeholder: false)
        else
          (emoji: null, placeholder: waiting && !_settled.contains(word)),
    ];
    final placeholderColor = Theme.of(
      context,
    ).colorScheme.surfaceContainerHighest;
    return PracticeStartIconLines(
      slots: [
        for (final (:emoji, :placeholder) in slots)
          if (emoji == null && !placeholder)
            null
          else
            SizedBox.square(
              key: ValueKey(emoji),
              dimension: PracticeStartIconLines.slotSize,
              child: Center(
                child: emoji != null
                    ? Text(
                        emoji,
                        // Room for the emoji glyph's full height, which a
                        // 40px font overruns at the default line height.
                        style: const TextStyle(fontSize: 40.0, height: 1.2),
                        overflow: TextOverflow.visible,
                      )
                    : Container(
                        width: 24.0,
                        height: 24.0,
                        decoration: BoxDecoration(
                          color: placeholderColor,
                          shape: BoxShape.circle,
                        ),
                      ),
              ),
            ),
      ],
    );
  }
}
