/// Off the web there is no browser to ask.
class BrowserMicrophone {
  static Future<BrowserMicrophone> open() async => BrowserMicrophone();

  void close() {}
}
