import 'package:matrix/matrix.dart';

import 'package:fluffychat/widgets/matrix.dart';

/// A [Matrix] for a widget test: `Matrix.of` finds it, and nothing starts.
class TestMatrix extends Matrix {
  const TestMatrix({
    required super.clients,
    required super.store,
    required super.child,
    super.key,
  });

  @override
  MatrixState createState() => TestMatrixState();
}

/// The state of [TestMatrix]. It skips the real `initState`, which registers
/// clients, listeners and controllers.
class TestMatrixState extends MatrixState {
  @override
  // ignore: must_call_super
  void initState() {}
}

/// A [MatrixState] outside any widget tree, for code that only asks for the
/// signed-in client.
class FakeMatrixState extends MatrixState {
  FakeMatrixState(this._client);

  final Client _client;

  @override
  // ignore: must_call_super
  void initState() {}

  @override
  Client get client => _client;
}
