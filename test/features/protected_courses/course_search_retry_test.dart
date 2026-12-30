import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/routes/courses/course_search_view.dart';

void main() {
  MatrixException refusal(String control) => MatrixException.fromJson({
    'errcode': 'M_FORBIDDEN',
    'error': 'Forbidden',
    'org.pangea.control': control,
  });

  test('a control refusal offers no retry', () {
    expect(courseSearchOffersRetry(refusal('outside.other_courses')), isFalse);
  });

  test('the server not able to confirm keeps the retry', () {
    expect(courseSearchOffersRetry(refusal('unavailable')), isTrue);
  });

  test('a transient or other failure keeps the retry', () {
    expect(courseSearchOffersRetry(Exception('network down')), isTrue);
    expect(
      courseSearchOffersRetry(
        MatrixException.fromJson({'errcode': 'M_FORBIDDEN', 'error': 'no'}),
      ),
      isTrue,
    );
  });
}
