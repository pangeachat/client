import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/widgets/customized_svg.dart';
import 'package:fluffychat/pangea/morphs/morph_features_enum.dart';
import 'package:fluffychat/pangea/morphs/morph_icon.dart';
import 'package:fluffychat/pangea/morphs/morph_icon_files.dart';

/// The app asked the assets bucket for grammar icons that do not exist (#9971).
void main() {
  String? file(MorphFeaturesEnum feature, [String? tag]) =>
      MorphIconFiles.fileName(feature, tag);

  test('a tag or feature with its own icon uses it', () {
    expect(file(MorphFeaturesEnum.Case), 'case_.svg');
    expect(file(MorphFeaturesEnum.Case, 'Acc'), 'case_acc.svg');
    expect(file(MorphFeaturesEnum.PronType, 'Int,Rel'), 'prontype_int,rel.svg');
  });

  test("a tag with no icon uses its feature's", () {
    expect(file(MorphFeaturesEnum.Case, 'Acc,Dat'), 'case_.svg');
    expect(file(MorphFeaturesEnum.NumType, 'Card'), 'numtype_.svg');
    expect(file(MorphFeaturesEnum.NumForm, 'Word'), 'numform.svg');
  });

  test('an icon whose file name breaks the pattern is found', () {
    expect(file(MorphFeaturesEnum.Pos, 'PHRASALV'), 'pos_phrasav.svg');
    expect(file(MorphFeaturesEnum.NumForm), 'numform.svg');
  });

  testWidgets('a feature with no icon file shows its built-in icon and '
      'requests nothing', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MorphIcon(feature: MorphFeaturesEnum.Foreign, tag: 'Yes'),
      ),
    );

    expect(find.byIcon(Icons.language), findsOneWidget);
    expect(find.byType(CustomizedSvg), findsNothing);
  });
}
