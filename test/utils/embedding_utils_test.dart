import 'package:flutter_ai_sdk/flutter_ai_sdk.dart';
import 'package:test/test.dart';

void main() {
  group('cosineSimilarity', () {
    test('returns 1 for identical vectors', () {
      expect(cosineSimilarity([1, 2, 3], [1, 2, 3]), closeTo(1.0, 1e-9));
    });

    test('returns 0 for orthogonal vectors', () {
      expect(cosineSimilarity([1, 0], [0, 1]), closeTo(0.0, 1e-9));
    });

    test('returns -1 for opposite vectors', () {
      expect(cosineSimilarity([1, 2], [-1, -2]), closeTo(-1.0, 1e-9));
    });

    test('is insensitive to vector magnitude (only direction matters)', () {
      final similarity = cosineSimilarity([1, 1], [2, 2]);
      expect(similarity, closeTo(1.0, 1e-9));
    });

    test('throws ArgumentError for mismatched lengths', () {
      expect(
        () => cosineSimilarity([1, 2], [1, 2, 3]),
        throwsArgumentError,
      );
    });

    test('throws ArgumentError for a zero vector', () {
      expect(
        () => cosineSimilarity([0, 0], [1, 2]),
        throwsArgumentError,
      );
    });
  });
}
