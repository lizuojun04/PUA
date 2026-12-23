part of 'companion_memory_store.dart';

typedef _ReplayedReceipt = ({String table, String id, String? hostRequest, String checksum});

extension CompanionScreenUsageStore on CompanionMemoryStore {
  bool deferScreenUsage({
    required String archiveId,
    required String requestId,
    required String provider,
    required String model,
    required Map<String, Object?> usage,
    int? observedSentAtMs,
    bool notSent = false,
  }) {
    return _writeScreenReceipt((journal) {
      journal.execute('BEGIN IMMEDIATE');
      _saveUsageReceipt(journal, 'receipts', archiveId, requestId, provider, model, usage);
      if (observedSentAtMs != null) {
        _saveUsageReceipt(journal, 'confirmed_receipts', archiveId, requestId, provider, model, [observedSentAtMs, usage]);
      }
      if (notSent) {
        _saveUsageReceipt(journal, 'unsent_receipts', archiveId, requestId, provider, model, [false, usage]);
      }
      journal.execute('COMMIT');
    });
  }

  bool _writeScreenReceipt(void Function(Database) write, {bool waitForLock = true, bool retryAfterIsolation = false}) {
    SqliteException? failure;
    final saved = _withScreenUsageJournal(write, create: true, waitForLock: waitForLock, onFailure: (error) => failure = error);
    if (failure case final error? when _damagedJournal(error)) {
      var isolated = false;
      final polling = _pollingRecoveryJournal;
      final timeout = waitForLock ? null : _db.select('PRAGMA busy_timeout').single.values.single as int;
      try {
        if (timeout != null) {
          _pollingRecoveryJournal = true;
          _db.execute('PRAGMA busy_timeout=0');
        }
        _retryDeferredScreenUsage(recoverOriginals: true, damagedWrite: error,
            onIsolation: retryAfterIsolation ? () => isolated = true : null,
            pendingEarlierScreenIds: _pendingEarlierPhoneScreens?.call() ?? const <String>{});
      } finally {
        _pollingRecoveryJournal = polling;
        if (timeout != null) _db.execute('PRAGMA busy_timeout=$timeout');
      }
      if (isolated) {
        return _withScreenUsageJournal(write, create: true, waitForLock: waitForLock);
      }
    }
    return saved;
  }

  bool deferNoticeUsage({
    required String requestId,
    required String provider,
    required String model,
    required Map<String, Object?> usage,
  }) => _writeScreenReceipt((journal) {
    _saveUsageReceipt(journal, 'notice_receipts', archiveId, requestId, provider, model, usage);
  }, retryAfterIsolation: true);

  void _saveUsageReceipt(Database journal, String table, String archiveId, String requestId,
      String provider, String model, Object payload) {
    journal.execute('''CREATE TABLE IF NOT EXISTS $table (
      archive_id TEXT NOT NULL, request_id TEXT NOT NULL, provider TEXT NOT NULL,
      model TEXT NOT NULL, raw_usage TEXT NOT NULL, checksum TEXT NOT NULL, PRIMARY KEY(archive_id, request_id)
    )''');
    final identity = [archiveId, requestId, provider, model];
    if (_sameReceiptPayload(_savedUsageReceipt(journal, table, identity), payload)) return;
    final receipt = [...identity, jsonEncode(payload)];
    journal.execute('INSERT INTO $table VALUES(?,?,?,?,?,?)', [...receipt, _screenUsageChecksum(receipt)]);
  }

  String? _savedUsageReceipt(Database journal, String table, List<Object?> identity) {
    final saved = journal.select('''SELECT raw_usage,checksum FROM $table
      WHERE archive_id=? AND request_id=? AND provider=? AND model=?''', identity);
    if (saved.isEmpty) return null;
    final stored = saved.single['raw_usage'];
    return stored is String && _screenUsageChecksum([...identity, stored]) == saved.single['checksum'] ? stored : null;
  }

  void recordUnsentUsage(String id, Map<String, Object?> usage) => _transaction(() {
    _recordUnsentUsage(_request(id), usage);
  });

  void _recordUnsentUsage(Row row, Map<String, Object?> usage) {
    if (row['sent_at_ms'] != null || (row['state'] == 'released' && row['terminal'] != 'not_sent')) throw _conflict;
    _storeUsage(row, usage);
    if (row['state'] != 'released') {
      _db.execute("UPDATE memory_requests SET state='released',terminal='not_sent' WHERE id=?", [row['id']]);
    }
  }

  void retryDeferredScreenUsage() {
    _retrySettledReceiptCleanup();
    _retryDeferredScreenUsage(recoverOriginals: _originalRecoveryFailure != null,
        pendingEarlierScreenIds: _pendingEarlierPhoneScreens?.call() ?? const <String>{});
  }

  void _retryDeferredScreenUsage({
    required bool recoverOriginals, String? throughId, int? throughTime, Set<String> pendingEarlierScreenIds = const {},
    SqliteException? damagedWrite, bool observedOriginal = false, void Function()? onIsolation,
  }) {
    SqliteException? usageFailure;
    final expiredProofs = <(String, Object?)>{};
    void replay(Database journal) {
      final archiveId = archive['id']! as String;
      final tables = journal.select("SELECT name FROM sqlite_master WHERE type='table'").map((row) => row['name']).toSet();
      final disputed = <String>{};
      var unreadable = damagedWrite;
      var readablePrimary = true;
      for (final table in ['receipts', 'confirmed_receipts', 'unsent_receipts', 'notice_receipts']) {
        if (!tables.contains(table)) continue;
        Iterable<Row> saved;
        try {
          saved = journal.select('SELECT * FROM $table WHERE archive_id=?', [archiveId]);
        } on SqliteException catch (error) {
          if (!_damagedUsagePage(error)) rethrow;
          unreadable ??= error;
          if (table == 'receipts') readablePrimary = false;
          log('Companion could not read journal table $table (SQLite ${error.extendedResultCode})',
              name: 'companion.memory');
          saved = _readableUsageRows(journal, table).where((row) => row['archive_id'] == archiveId);
        }
        _replayScreenUsage(journal, table, saved, disputed, hasUnsentProofs: tables.contains('unsent_receipts'),
            deferLockedCleanup: recoverOriginals || _pollingRecoveryJournal,
            readablePrimary: readablePrimary, expiredProofs: expiredProofs);
      }
      if (unreadable != null) throw unreadable;
    }
    _withScreenUsageJournal(create: false, checkWholeJournal: true, expiredProofs: expiredProofs, onIsolation: onIsolation,
        beforeIsolatingOriginals: recoverOriginals ? (journal) => _replayOriginals(journal, throughId: throughId, throughTime: throughTime,
            pendingEarlierScreenIds: pendingEarlierScreenIds, salvaging: true) : null,
        onFailure: (error) => usageFailure = error, (journal) {
      if (recoverOriginals || !_pollingRecoveryJournal) return replay(journal);
      final timeout = _db.select('PRAGMA busy_timeout').single.values.single as int;
      _db.execute('PRAGMA busy_timeout=0');
      try {
        replay(journal);
      } finally {
        _db.execute('PRAGMA busy_timeout=$timeout');
      }
    });
    if (!recoverOriginals) return;
    if (usageFailure case final error?) {
      if (const [SqlError.SQLITE_BUSY, SqlError.SQLITE_LOCKED, SqlError.SQLITE_FULL].contains(error.resultCode)) {
        final probe = _probeTranscriptOriginal(verifyReceipts: true,
            throughId: throughId, pendingEarlierScreenIds: pendingEarlierScreenIds);
        final keepOnBusy = observedOriginal || _recoveringOnOpen || _originalRecoveryFailure != null;
        _originalRecoveryFailure = probe == _TranscriptProbe.pending || (probe == _TranscriptProbe.busy && keepOnBusy)
            ? error : null;
        return;
      }
      log('Companion could not replay usage before journaled originals (SQLite ${error.extendedResultCode})',
          name: 'companion.memory');
    }
    _recoverDeferredOriginals(throughId: throughId, throughTime: throughTime, pendingEarlierScreenIds: pendingEarlierScreenIds,
        onIsolation: onIsolation);
  }

  void _replayScreenUsage(Database journal, String table, Iterable<Row> receipts, Set<String> disputed, {
    required bool hasUnsentProofs, required bool deferLockedCleanup, required bool readablePrimary,
    required Set<(String, Object?)> expiredProofs,
  }) {
    for (final saved in receipts) {
      final receipt = _journalUsage(table, saved);
      if (receipt == null) continue;
      final requestId = saved['request_id'] as String;
      final (:usage, sentAt: observedSentAtMs, :notSent) = receipt;
      final terminal = usage['terminal'] as String;
      var retain = false;
      _ReplayedReceipt? settledProof;
      void awaitEvidence(Row row) {
        retain = true;
        final since = (row['uncertain_at_ms'] ?? row['reserved_at_ms']) as int;
        final hasFirstReceipt = table == 'receipts' || disputed.contains(requestId);
        final pending = row['state'] == 'reserved' || row['terminal'] == 'dispatch_unknown' ||
            (hasFirstReceipt && row['terminal'] == 'not_sent' && row['raw_usage'] == null);
        if (row['sent_at_ms'] != null || !pending || _now() - since >= Duration.millisecondsPerDay) {
          expiredProofs.add((table, saved['checksum']));
        }
      }
      _transaction(() {
        final rows = _db.select(
          'SELECT * FROM memory_requests WHERE id=? AND category=? AND provider=? AND model=?',
          [requestId, table == 'notice_receipts' ? 'notice' : 'chat', saved['provider'], saved['model']],
        );
        if (rows.isEmpty) return;
        final row = rows.single;
        if ((table == 'unsent_receipts' && disputed.contains(requestId)) ||
            (notSent && !readablePrimary && !_sameReceiptPayload(row['raw_usage'], usage))) {
          awaitEvidence(row);
          return;
        }
        if (row['raw_usage'] != null && !_sameReceiptPayload(row['raw_usage'], usage)) {
          if (notSent && row['sent_at_ms'] == null && row['state'] != 'released') awaitEvidence(row);
          return;
        }
        if (notSent) {
          if (row['sent_at_ms'] == null && (row['state'] != 'released' || row['terminal'] == 'not_sent')) {
            _recordUnsentUsage(row, usage);
          }
          return;
        }
        if (row['state'] == 'released' || (row['sent_at_ms'] == null && row['uncertain_at_ms'] == null)) {
          if (table == 'receipts' && hasUnsentProofs && row['raw_usage'] == null && row['sent_at_ms'] == null &&
              (row['state'] == 'reserved' || row['terminal'] == 'not_sent')) {
            final String? proof;
            try {
              proof = _savedUsageReceipt(journal, 'unsent_receipts',
                  [saved['archive_id'], requestId, saved['provider'], saved['model']]);
            } on SqliteException catch (error) {
              if (error.resultCode != SqlError.SQLITE_CORRUPT) rethrow;
              disputed.add(requestId);
              awaitEvidence(row);
              return;
            }
            if (proof != null && _sameReceiptPayload(proof, [false, usage])) {
              _recordUnsentUsage(row, usage);
              settledProof = (table: 'unsent_receipts', id: requestId, hostRequest: null,
                checksum: _screenUsageChecksum([saved['archive_id'], requestId, saved['provider'], saved['model'], proof]));
            } else if (proof != null) {
              disputed.add(requestId);
              awaitEvidence(row);
            }
          }
          return;
        }
        final interrupted = row['state'] == 'interrupted' && row['terminal'] == 'interrupted';
        if (row['terminal'] != null &&
            row['terminal'] != terminal &&
            !interrupted &&
            row['terminal'] != 'dispatch_unknown') {
          return;
        }
        _recordUsage(row, usage);
        if (observedSentAtMs != null && row['sent_at_ms'] == null && row['terminal'] == 'dispatch_unknown') {
          _db.execute("UPDATE memory_requests SET sent_at_ms=?,state='finished',terminal=? WHERE id=?", [
            observedSentAtMs, terminal, row['id'],
          ]);
        } else if (row['sent_at_ms'] != null && (row['terminal'] == null || interrupted)) {
          _db.execute("UPDATE memory_requests SET state='finished',terminal=? WHERE id=?", [terminal, row['id']]);
        }
      });
      if (retain) continue;
      _deleteReplayedReceipt(journal, deferLockedCleanup,
          (table: table, id: saved['request_id']! as String, hostRequest: null, checksum: saved['checksum']! as String));
      if (settledProof case final proof?) _deleteReplayedReceipt(journal, deferLockedCleanup, proof);
    }
  }

  void _deleteReceiptCopy(Database journal, _ReplayedReceipt receipt) {
    final sourceKey = receipt.table == 'shown_screen_lines' || receipt.hostRequest != null ? 'source_id' : 'request_id';
    final hostKey = receipt.hostRequest == null ? '' : ' AND request_id=?';
    journal.execute('DELETE FROM ${receipt.table} WHERE archive_id=? AND $sourceKey=?$hostKey AND checksum=?',
        [archiveId, receipt.id, ?receipt.hostRequest, receipt.checksum]);
  }

  void _deleteReplayedReceipt(Database journal, bool deferLockedCleanup, _ReplayedReceipt receipt) {
    if (!journal.autocommit) {
      _settledReceiptCleanup.add(receipt);
      return;
    }
    try {
      _deleteReceiptCopy(journal, receipt);
      _settledReceiptCleanup.remove(receipt);
    } on SqliteException catch (error) {
      if (_damagedUsagePage(error)) {
        _settledDamagedCopies.add((receipt.table, receipt.checksum));
        return;
      }
      if (!deferLockedCleanup ||
          !const {SqlError.SQLITE_BUSY, SqlError.SQLITE_LOCKED, SqlError.SQLITE_READONLY, SqlError.SQLITE_FULL}
              .contains(error.resultCode)) {
        rethrow;
      }
      _settledReceiptCleanup.add(receipt);
    }
  }

  void _retrySettledReceiptCleanup({void Function()? onIsolation}) {
    if (_settledReceiptCleanup.isEmpty) return;
    final done = _withScreenUsageJournal(create: false, ifMissing: true, waitForLock: false, onIsolation: onIsolation, (journal) {
      journal.execute('PRAGMA secure_delete=ON');
      final tables = journal.select("SELECT name FROM sqlite_master WHERE type='table'").map((entry) => entry['name']).toSet();
      _settledReceiptCleanup.removeWhere((receipt) {
        if (tables.contains(receipt.table)) _deleteReceiptCopy(journal, receipt);
        return true;
      });
    });
    if (done) _settledReceiptCleanup.clear();
  }

  void _prepareOriginalReceiptOrder(Database journal) {
    journal.execute('''CREATE TABLE IF NOT EXISTS shown_screen_lines (
      archive_id TEXT NOT NULL, source_id TEXT NOT NULL, cutoff INTEGER NOT NULL,
      session_id TEXT NOT NULL, character_id TEXT, host_key TEXT, words TEXT NOT NULL,
      said_at INTEGER NOT NULL, offset_minutes INTEGER NOT NULL, saw TEXT, app_label TEXT,
      checksum TEXT NOT NULL, PRIMARY KEY(archive_id,source_id)
    );
    CREATE TABLE IF NOT EXISTS completed_chat_replies (
      archive_id TEXT NOT NULL, request_id TEXT NOT NULL, source_id TEXT NOT NULL, source_rev INTEGER NOT NULL,
      control_revision INTEGER NOT NULL, words TEXT NOT NULL, said_at INTEGER NOT NULL, offset_minutes INTEGER NOT NULL,
      checksum TEXT NOT NULL, PRIMARY KEY(archive_id, request_id)
    );
    CREATE TABLE IF NOT EXISTS confirmed_host_replies (
      archive_id TEXT NOT NULL, source_id TEXT NOT NULL, request_id TEXT NOT NULL, source_rev INTEGER NOT NULL,
      control_revision INTEGER NOT NULL, words TEXT NOT NULL, said_at INTEGER NOT NULL, offset_minutes INTEGER NOT NULL,
      checksum TEXT NOT NULL, PRIMARY KEY(archive_id, source_id, request_id)
    );
    CREATE TABLE IF NOT EXISTS original_receipt_order (
      receipt_table TEXT NOT NULL, slot INTEGER NOT NULL, UNIQUE(receipt_table,slot)
    )''');
    for (final table in ['shown_screen_lines', 'completed_chat_replies', 'confirmed_host_replies']) {
      journal.execute('''CREATE TRIGGER IF NOT EXISTS ${table}_record_order AFTER INSERT ON $table BEGIN
        INSERT INTO original_receipt_order(receipt_table,slot) VALUES('$table',NEW.rowid);
      END;
      CREATE TRIGGER IF NOT EXISTS ${table}_discard_order AFTER DELETE ON $table BEGIN
        DELETE FROM original_receipt_order WHERE receipt_table='$table' AND slot=OLD.rowid;
      END''');
    }
  }

  bool _withScreenUsageJournal(void Function(Database) action, {
    required bool create, bool ifMissing = false, bool waitForLock = true, bool checkWholeJournal = false,
    bool Function(Database)? beforeIsolatingOriginals, Set<(String, Object?)> expiredProofs = const {},
    void Function(SqliteException)? onFailure, void Function()? onIsolation,
  }) {
    if (_mainFile.isEmpty) return ifMissing;
    final path = '$_mainFile.screen-usage.sqlite';
    if (!create && !File(path).existsSync()) {
      if (!ifMissing) return false;
      try {
        File(path).lastModifiedSync();
      } on PathNotFoundException {
        return true;
      }
    }
    Database? journal, guard;
    try {
      journal = sqlite3.open(path, mode: create ? OpenMode.readWriteCreate : OpenMode.readWrite);
      if (create) guard = _usageWriterGuard(path);
      journal.execute(!waitForLock || _pollingRecoveryJournal ? 'PRAGMA busy_timeout=0' : 'PRAGMA busy_timeout=1000');
      action(journal);
      if (!create && _settledDamagedCopies.isNotEmpty) {
        journal.config.setIntConfig(_noCheckpointOnClose, 1);
        journal.close();
        journal = null;
        final result = CompanionHostUsageJournal._isolateUnreadableUsageJournal(path, SqlError.SQLITE_CORRUPT, archiveId,
            _settledDamagedCopies, checkWholeJournal: true);
        if (result == _JournalIsolation.isolated) onIsolation?.call();
      }
      return true;
    } on SqliteException catch (error) {
      if (_damagedUsagePage(error)) journal?.config.setIntConfig(_noCheckpointOnClose, 1);
      if ((beforeIsolatingOriginals != null || checkWholeJournal) && _damagedJournal(error)) {
        journal?.close();
        journal = null;
        guard?.close();
        guard = null;
        try {
          final result = CompanionHostUsageJournal._isolateUnreadableUsageJournal(path, error.resultCode, archiveId,
              _settledDamagedCopies, checkWholeJournal: checkWholeJournal, beforeIsolatingOriginals: beforeIsolatingOriginals,
              expiredProofs: expiredProofs);
          if (result == _JournalIsolation.isolated) onIsolation?.call();
        } on SqliteException catch (recoveryError) {
          onFailure?.call(recoveryError);
          return false;
        }
      }
      onFailure?.call(error);
      return false;
    } finally {
      journal?.close();
      guard?.close();
    }
  }
}

bool _damagedJournal(SqliteException error) =>
    error.resultCode == SqlError.SQLITE_CORRUPT || error.resultCode == SqlError.SQLITE_NOTADB;

String _screenUsageChecksum(List<Object?> receipt) => sha256.convert(utf8.encode(jsonEncode(receipt))).toString();
