import 'dart:math' as math;

/// Fisher's exact test on a 2×2 table, one-sided.
///
/// ```
///              outcome   no outcome
/// exposed         a          b
/// not exposed     c          d
/// ```
class Fisher {
  Fisher._();

  static final List<double> _logFactorial = [0];

  static double _lf(int n) {
    while (_logFactorial.length <= n) {
      final k = _logFactorial.length;
      _logFactorial.add(_logFactorial[k - 1] + math.log(k));
    }
    return _logFactorial[n];
  }

  /// The probability of exactly this table with these margins.
  static double _p(int a, int b, int c, int d) {
    final n = a + b + c + d;
    return math.exp(
      _lf(a + b) +
          _lf(c + d) +
          _lf(a + c) +
          _lf(b + d) -
          _lf(n) -
          _lf(a) -
          _lf(b) -
          _lf(c) -
          _lf(d),
    );
  }

  /// P(a or more), with the margins fixed: small when the outcome came
  /// more often after exposure than chance would give.
  static double greater(int a, int b, int c, int d) {
    final row1 = a + b, col1 = a + c, n = a + b + c + d;
    final maxA = math.min(row1, col1);
    var p = 0.0;
    for (var x = a; x <= maxA; x++) {
      final xb = row1 - x, xc = col1 - x, xd = n - row1 - col1 + x;
      if (xb < 0 || xc < 0 || xd < 0) continue;
      p += _p(x, xb, xc, xd);
    }
    return math.min(1, p);
  }

  /// P(a or fewer), with the margins fixed: small when the outcome came
  /// less often after exposure than chance would give.
  static double less(int a, int b, int c, int d) {
    final row1 = a + b, col1 = a + c, n = a + b + c + d;
    final minA = math.max(0, row1 + col1 - n);
    var p = 0.0;
    for (var x = minA; x <= a; x++) {
      final xb = row1 - x, xc = col1 - x, xd = n - row1 - col1 + x;
      if (xb < 0 || xc < 0 || xd < 0) continue;
      p += _p(x, xb, xc, xd);
    }
    return math.min(1, p);
  }
}
