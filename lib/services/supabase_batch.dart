/// Splits large `in (...)` filters into several smaller requests.
///
/// PostgREST puts the id list in the URL, so a filter with hundreds of ids
/// eventually exceeds request-size limits and fails outright. Chunks run in
/// parallel; results come back concatenated, so callers that need an order
/// sort afterwards.
class SupabaseBatch {
  SupabaseBatch._();

  static const int chunkSize = 150;

  static Future<List<Map<String, dynamic>>> inChunks<T>(
    List<T> ids,
    Future<List<dynamic>> Function(List<T> chunk) run, {
    int size = chunkSize,
  }) async {
    if (ids.isEmpty) return [];
    final unique = ids.toSet().toList();
    final futures = <Future<List<dynamic>>>[
      for (var i = 0; i < unique.length; i += size)
        run(unique.sublist(
            i, i + size > unique.length ? unique.length : i + size)),
    ];
    final results = await Future.wait(futures);
    return [
      for (final list in results)
        for (final row in list) Map<String, dynamic>.from(row as Map),
    ];
  }
}
