/// Reads a number out of loosely typed JSON: null, int, double, numeric
/// String (Postgres `numeric` often arrives as one). Anything else is 0.
double asDouble(dynamic value) {
  if (value == null) return 0.0;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString()) ?? 0.0;
}
