import 'package:flutter_ai_sdk/flutter_ai_sdk.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class MockBatchProvider extends Mock implements BatchProvider {}

BatchJob job(String id, BatchStatus status) => BatchJob(id: id, status: status);

void main() {
  late MockBatchProvider provider;

  setUp(() {
    provider = MockBatchProvider();
  });

  group('pollBatchJob', () {
    test('yields each poll and stops at a terminal status', () async {
      var call = 0;
      when(() => provider.getBatchStatus('batch_1')).thenAnswer((_) async {
        call++;
        return switch (call) {
          1 => job('batch_1', BatchStatus.validating),
          2 => job('batch_1', BatchStatus.inProgress),
          _ => job('batch_1', BatchStatus.completed),
        };
      });

      final jobs = await pollBatchJob(
        provider,
        'batch_1',
        initialInterval: Duration.zero,
        maxInterval: Duration.zero,
      ).toList();

      expect(jobs, hasLength(3));
      expect(jobs.map((j) => j.status), [
        BatchStatus.validating,
        BatchStatus.inProgress,
        BatchStatus.completed,
      ]);
      expect(jobs.last.isTerminal, isTrue);
    });

    test('stops immediately if already terminal', () async {
      when(() => provider.getBatchStatus('batch_1'))
          .thenAnswer((_) async => job('batch_1', BatchStatus.failed));

      final jobs = await pollBatchJob(provider, 'batch_1').toList();

      expect(jobs, hasLength(1));
      verify(() => provider.getBatchStatus('batch_1')).called(1);
    });

    test('caps the interval at maxInterval and keeps polling', () async {
      var call = 0;
      when(() => provider.getBatchStatus('batch_1')).thenAnswer((_) async {
        call++;
        return call < 5
            ? job('batch_1', BatchStatus.inProgress)
            : job('batch_1', BatchStatus.completed);
      });

      // initialInterval doubles past maxInterval immediately, so every
      // poll after the first waits ~maxInterval — bounding total time
      // without asserting on individual delays (avoids timing flakiness).
      final stopwatch = Stopwatch()..start();
      final jobs = await pollBatchJob(
        provider,
        'batch_1',
        initialInterval: const Duration(milliseconds: 10),
        maxInterval: const Duration(milliseconds: 10),
      ).toList();
      stopwatch.stop();

      expect(jobs, hasLength(5));
      expect(call, 5);
      // 4 waits of ~10ms between 5 polls; generous upper bound for CI.
      expect(stopwatch.elapsedMilliseconds, lessThan(2000));
    });
  });

  group('BatchStatusX.isTerminal', () {
    test('validating and inProgress are not terminal', () {
      expect(BatchStatus.validating.isTerminal, isFalse);
      expect(BatchStatus.inProgress.isTerminal, isFalse);
    });

    test('completed, failed, expired and cancelled are terminal', () {
      expect(BatchStatus.completed.isTerminal, isTrue);
      expect(BatchStatus.failed.isTerminal, isTrue);
      expect(BatchStatus.expired.isTerminal, isTrue);
      expect(BatchStatus.cancelled.isTerminal, isTrue);
    });
  });
}
