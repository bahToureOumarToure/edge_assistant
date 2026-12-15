/// Drift-backed [OutboxPort] managing offline-first measurement batches.
library;

import 'dart:convert';

import 'package:adapters/src/storage/edge_assistant_database.dart';
import 'package:domain/domain.dart';
import 'package:drift/drift.dart';

/// Persistent SQLite transactional outbox implementing [OutboxPort].
class DriftOutboxAdapter implements OutboxPort {
  /// Creates a [DriftOutboxAdapter] bound to `_db`.
  const new(this._db);

  final EdgeAssistantDatabase _db;

  @override
  Future<Result<List<OutboxEntry>>> pendingBatch({
    required int limit,
    DateTime? now,
  }) async {
    if (limit <= 0) {
      return const Err(
        ValidationFailure(message: 'La taille de lot doit être positive.'),
      );
    }

    try {
      final nowMs = (now ?? DateTime.now().toUtc())
          .toUtc()
          .millisecondsSinceEpoch;
      final rows = await _db
          .customSelect(
            '''
            SELECT id, payload_json, created_at_ms, attempt_count,
                   next_retry_at_ms, last_error, status
            FROM outbox_entries
            WHERE status = 'pending'
              AND (next_retry_at_ms IS NULL OR next_retry_at_ms <= ?)
            ORDER BY id ASC
            LIMIT ?
            ''',
            variables: [
              Variable.withInt(nowMs),
              Variable.withInt(limit),
            ],
          )
          .get();

      final entries = <OutboxEntry>[];
      for (final row in rows) {
        final id = UuidV7.parse(row.read<String>('id'));
        final payload = jsonDecode(row.read<String>('payload_json'));
        final measurement = Measurement.fromJson(
          (payload as Map<Object?, Object?>).cast<String, Object?>(),
        );
        final nextRetryMs = row.readNullable<int>('next_retry_at_ms');
        entries.add(
          OutboxEntry(
            id: id,
            measurement: measurement,
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              row.read<int>('created_at_ms'),
              isUtc: true,
            ),
            attemptCount: row.read<int>('attempt_count'),
            nextRetryAt: nextRetryMs == null
                ? null
                : DateTime.fromMillisecondsSinceEpoch(
                    nextRetryMs,
                    isUtc: true,
                  ),
            lastError: row.readNullable<String>('last_error'),
            status: OutboxStatus.values.byName(row.read<String>('status')),
          ),
        );
      }

      return Success(entries);
    } on Object catch (error) {
      return Err(
        StorageFailure(
          message: "Impossible de lire les lots en attente dans l'outbox.",
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> markSent(List<UuidV7> ids) async {
    if (ids.isEmpty) return const Success(null);

    try {
      await _db.transaction(() async {
        final placeholders = List<String>.filled(ids.length, '?').join(', ');
        await _db.customUpdate(
          'DELETE FROM outbox_entries WHERE id IN ($placeholders)',
          variables: [
            for (final id in ids) Variable.withString(id.value),
          ],
        );
      });
      return const Success(null);
    } on Object catch (error) {
      return Err(
        StorageFailure(
          message: "Impossible de supprimer les lignes confirmées de l'outbox.",
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> markFailed({
    required UuidV7 id,
    required String error,
    required DateTime? nextRetryAt,
    required bool permanent,
  }) async {
    try {
      final status = permanent
          ? OutboxStatus.failedPermanent.name
          : OutboxStatus.pending.name;
      await _db.customUpdate(
        '''
        UPDATE outbox_entries
        SET attempt_count = attempt_count + 1,
            last_error = ?,
            next_retry_at_ms = ?,
            status = ?
        WHERE id = ?
        ''',
        variables: [
          Variable.withString(error),
          Variable<int>(nextRetryAt?.toUtc().millisecondsSinceEpoch),
          Variable.withString(status),
          Variable.withString(id.value),
        ],
      );
      return const Success(null);
    } on Object catch (err) {
      return Err(
        StorageFailure(
          message: "Impossible de mettre à jour l'échec dans l'outbox.",
          cause: err,
        ),
      );
    }
  }

  @override
  Future<Result<int>> pendingCount() async {
    try {
      final row = await _db
          .customSelect(
            'SELECT COUNT(*) AS cnt FROM outbox_entries '
            "WHERE status = 'pending'",
          )
          .getSingle();
      return Success(row.read<int>('cnt'));
    } on Object catch (error) {
      return Err(
        StorageFailure(
          message: "Impossible de compter l'outbox SQLite.",
          cause: error,
        ),
      );
    }
  }
}
