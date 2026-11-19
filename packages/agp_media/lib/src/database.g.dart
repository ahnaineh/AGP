// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'database.dart';

// ignore_for_file: type=lint
class Assets extends Table with TableInfo<Assets, Asset> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  Assets(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _identityMeta = const VerificationMeta(
    'identity',
  );
  late final GeneratedColumn<String> identity = GeneratedColumn<String>(
    'identity',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL PRIMARY KEY',
  );
  static const VerificationMeta _relativePathMeta = const VerificationMeta(
    'relativePath',
  );
  late final GeneratedColumn<String> relativePath = GeneratedColumn<String>(
    'relative_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL UNIQUE',
  );
  static const VerificationMeta _metadataMeta = const VerificationMeta(
    'metadata',
  );
  late final GeneratedColumn<String> metadata = GeneratedColumn<String>(
    'metadata',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _stateMeta = const VerificationMeta('state');
  late final GeneratedColumn<String> state = GeneratedColumn<String>(
    'state',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints:
        'NOT NULL CHECK (state IN (\'pending\', \'sealed\', \'ready\'))',
  );
  static const VerificationMeta _framesMeta = const VerificationMeta('frames');
  late final GeneratedColumn<int> frames = GeneratedColumn<int>(
    'frames',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _digestMeta = const VerificationMeta('digest');
  late final GeneratedColumn<String> digest = GeneratedColumn<String>(
    'digest',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  @override
  List<GeneratedColumn> get $columns => [
    identity,
    relativePath,
    metadata,
    state,
    frames,
    digest,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'assets';
  @override
  VerificationContext validateIntegrity(
    Insertable<Asset> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('identity')) {
      context.handle(
        _identityMeta,
        identity.isAcceptableOrUnknown(data['identity']!, _identityMeta),
      );
    } else if (isInserting) {
      context.missing(_identityMeta);
    }
    if (data.containsKey('relative_path')) {
      context.handle(
        _relativePathMeta,
        relativePath.isAcceptableOrUnknown(
          data['relative_path']!,
          _relativePathMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_relativePathMeta);
    }
    if (data.containsKey('metadata')) {
      context.handle(
        _metadataMeta,
        metadata.isAcceptableOrUnknown(data['metadata']!, _metadataMeta),
      );
    } else if (isInserting) {
      context.missing(_metadataMeta);
    }
    if (data.containsKey('state')) {
      context.handle(
        _stateMeta,
        state.isAcceptableOrUnknown(data['state']!, _stateMeta),
      );
    } else if (isInserting) {
      context.missing(_stateMeta);
    }
    if (data.containsKey('frames')) {
      context.handle(
        _framesMeta,
        frames.isAcceptableOrUnknown(data['frames']!, _framesMeta),
      );
    }
    if (data.containsKey('digest')) {
      context.handle(
        _digestMeta,
        digest.isAcceptableOrUnknown(data['digest']!, _digestMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {identity};
  @override
  Asset map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Asset(
      identity: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}identity'],
      )!,
      relativePath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}relative_path'],
      )!,
      metadata: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}metadata'],
      )!,
      state: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}state'],
      )!,
      frames: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}frames'],
      ),
      digest: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}digest'],
      ),
    );
  }

  @override
  Assets createAlias(String alias) {
    return Assets(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
}

class Asset extends DataClass implements Insertable<Asset> {
  final String identity;
  final String relativePath;
  final String metadata;
  final String state;
  final int? frames;
  final String? digest;
  const Asset({
    required this.identity,
    required this.relativePath,
    required this.metadata,
    required this.state,
    this.frames,
    this.digest,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['identity'] = Variable<String>(identity);
    map['relative_path'] = Variable<String>(relativePath);
    map['metadata'] = Variable<String>(metadata);
    map['state'] = Variable<String>(state);
    if (!nullToAbsent || frames != null) {
      map['frames'] = Variable<int>(frames);
    }
    if (!nullToAbsent || digest != null) {
      map['digest'] = Variable<String>(digest);
    }
    return map;
  }

  AssetsCompanion toCompanion(bool nullToAbsent) {
    return AssetsCompanion(
      identity: Value(identity),
      relativePath: Value(relativePath),
      metadata: Value(metadata),
      state: Value(state),
      frames: frames == null && nullToAbsent
          ? const Value.absent()
          : Value(frames),
      digest: digest == null && nullToAbsent
          ? const Value.absent()
          : Value(digest),
    );
  }

  factory Asset.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Asset(
      identity: serializer.fromJson<String>(json['identity']),
      relativePath: serializer.fromJson<String>(json['relative_path']),
      metadata: serializer.fromJson<String>(json['metadata']),
      state: serializer.fromJson<String>(json['state']),
      frames: serializer.fromJson<int?>(json['frames']),
      digest: serializer.fromJson<String?>(json['digest']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'identity': serializer.toJson<String>(identity),
      'relative_path': serializer.toJson<String>(relativePath),
      'metadata': serializer.toJson<String>(metadata),
      'state': serializer.toJson<String>(state),
      'frames': serializer.toJson<int?>(frames),
      'digest': serializer.toJson<String?>(digest),
    };
  }

  Asset copyWith({
    String? identity,
    String? relativePath,
    String? metadata,
    String? state,
    Value<int?> frames = const Value.absent(),
    Value<String?> digest = const Value.absent(),
  }) => Asset(
    identity: identity ?? this.identity,
    relativePath: relativePath ?? this.relativePath,
    metadata: metadata ?? this.metadata,
    state: state ?? this.state,
    frames: frames.present ? frames.value : this.frames,
    digest: digest.present ? digest.value : this.digest,
  );
  Asset copyWithCompanion(AssetsCompanion data) {
    return Asset(
      identity: data.identity.present ? data.identity.value : this.identity,
      relativePath: data.relativePath.present
          ? data.relativePath.value
          : this.relativePath,
      metadata: data.metadata.present ? data.metadata.value : this.metadata,
      state: data.state.present ? data.state.value : this.state,
      frames: data.frames.present ? data.frames.value : this.frames,
      digest: data.digest.present ? data.digest.value : this.digest,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Asset(')
          ..write('identity: $identity, ')
          ..write('relativePath: $relativePath, ')
          ..write('metadata: $metadata, ')
          ..write('state: $state, ')
          ..write('frames: $frames, ')
          ..write('digest: $digest')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(identity, relativePath, metadata, state, frames, digest);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Asset &&
          other.identity == this.identity &&
          other.relativePath == this.relativePath &&
          other.metadata == this.metadata &&
          other.state == this.state &&
          other.frames == this.frames &&
          other.digest == this.digest);
}

class AssetsCompanion extends UpdateCompanion<Asset> {
  final Value<String> identity;
  final Value<String> relativePath;
  final Value<String> metadata;
  final Value<String> state;
  final Value<int?> frames;
  final Value<String?> digest;
  final Value<int> rowid;
  const AssetsCompanion({
    this.identity = const Value.absent(),
    this.relativePath = const Value.absent(),
    this.metadata = const Value.absent(),
    this.state = const Value.absent(),
    this.frames = const Value.absent(),
    this.digest = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AssetsCompanion.insert({
    required String identity,
    required String relativePath,
    required String metadata,
    required String state,
    this.frames = const Value.absent(),
    this.digest = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : identity = Value(identity),
       relativePath = Value(relativePath),
       metadata = Value(metadata),
       state = Value(state);
  static Insertable<Asset> custom({
    Expression<String>? identity,
    Expression<String>? relativePath,
    Expression<String>? metadata,
    Expression<String>? state,
    Expression<int>? frames,
    Expression<String>? digest,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (identity != null) 'identity': identity,
      if (relativePath != null) 'relative_path': relativePath,
      if (metadata != null) 'metadata': metadata,
      if (state != null) 'state': state,
      if (frames != null) 'frames': frames,
      if (digest != null) 'digest': digest,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AssetsCompanion copyWith({
    Value<String>? identity,
    Value<String>? relativePath,
    Value<String>? metadata,
    Value<String>? state,
    Value<int?>? frames,
    Value<String?>? digest,
    Value<int>? rowid,
  }) {
    return AssetsCompanion(
      identity: identity ?? this.identity,
      relativePath: relativePath ?? this.relativePath,
      metadata: metadata ?? this.metadata,
      state: state ?? this.state,
      frames: frames ?? this.frames,
      digest: digest ?? this.digest,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (identity.present) {
      map['identity'] = Variable<String>(identity.value);
    }
    if (relativePath.present) {
      map['relative_path'] = Variable<String>(relativePath.value);
    }
    if (metadata.present) {
      map['metadata'] = Variable<String>(metadata.value);
    }
    if (state.present) {
      map['state'] = Variable<String>(state.value);
    }
    if (frames.present) {
      map['frames'] = Variable<int>(frames.value);
    }
    if (digest.present) {
      map['digest'] = Variable<String>(digest.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AssetsCompanion(')
          ..write('identity: $identity, ')
          ..write('relativePath: $relativePath, ')
          ..write('metadata: $metadata, ')
          ..write('state: $state, ')
          ..write('frames: $frames, ')
          ..write('digest: $digest, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class TrackRuns extends Table with TableInfo<TrackRuns, TrackRun> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  TrackRuns(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _sessionIdMeta = const VerificationMeta(
    'sessionId',
  );
  late final GeneratedColumn<String> sessionId = GeneratedColumn<String>(
    'session_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _trackIdMeta = const VerificationMeta(
    'trackId',
  );
  late final GeneratedColumn<String> trackId = GeneratedColumn<String>(
    'track_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _epochIdMeta = const VerificationMeta(
    'epochId',
  );
  late final GeneratedColumn<String> epochId = GeneratedColumn<String>(
    'epoch_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _startFrameMeta = const VerificationMeta(
    'startFrame',
  );
  late final GeneratedColumn<int> startFrame = GeneratedColumn<int>(
    'start_frame',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _stateMeta = const VerificationMeta('state');
  late final GeneratedColumn<String> state = GeneratedColumn<String>(
    'state',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints:
        'NOT NULL CHECK (state IN (\'recording\', \'stopped\', \'interrupted\'))',
  );
  static const VerificationMeta _reasonMeta = const VerificationMeta('reason');
  late final GeneratedColumn<String> reason = GeneratedColumn<String>(
    'reason',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  @override
  List<GeneratedColumn> get $columns => [
    sessionId,
    trackId,
    epochId,
    startFrame,
    state,
    reason,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'track_runs';
  @override
  VerificationContext validateIntegrity(
    Insertable<TrackRun> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('session_id')) {
      context.handle(
        _sessionIdMeta,
        sessionId.isAcceptableOrUnknown(data['session_id']!, _sessionIdMeta),
      );
    } else if (isInserting) {
      context.missing(_sessionIdMeta);
    }
    if (data.containsKey('track_id')) {
      context.handle(
        _trackIdMeta,
        trackId.isAcceptableOrUnknown(data['track_id']!, _trackIdMeta),
      );
    } else if (isInserting) {
      context.missing(_trackIdMeta);
    }
    if (data.containsKey('epoch_id')) {
      context.handle(
        _epochIdMeta,
        epochId.isAcceptableOrUnknown(data['epoch_id']!, _epochIdMeta),
      );
    } else if (isInserting) {
      context.missing(_epochIdMeta);
    }
    if (data.containsKey('start_frame')) {
      context.handle(
        _startFrameMeta,
        startFrame.isAcceptableOrUnknown(data['start_frame']!, _startFrameMeta),
      );
    } else if (isInserting) {
      context.missing(_startFrameMeta);
    }
    if (data.containsKey('state')) {
      context.handle(
        _stateMeta,
        state.isAcceptableOrUnknown(data['state']!, _stateMeta),
      );
    } else if (isInserting) {
      context.missing(_stateMeta);
    }
    if (data.containsKey('reason')) {
      context.handle(
        _reasonMeta,
        reason.isAcceptableOrUnknown(data['reason']!, _reasonMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {sessionId, trackId, epochId};
  @override
  TrackRun map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TrackRun(
      sessionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}session_id'],
      )!,
      trackId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}track_id'],
      )!,
      epochId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}epoch_id'],
      )!,
      startFrame: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}start_frame'],
      )!,
      state: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}state'],
      )!,
      reason: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}reason'],
      ),
    );
  }

  @override
  TrackRuns createAlias(String alias) {
    return TrackRuns(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY(session_id, track_id, epoch_id)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class TrackRun extends DataClass implements Insertable<TrackRun> {
  final String sessionId;
  final String trackId;
  final String epochId;
  final int startFrame;
  final String state;
  final String? reason;
  const TrackRun({
    required this.sessionId,
    required this.trackId,
    required this.epochId,
    required this.startFrame,
    required this.state,
    this.reason,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['session_id'] = Variable<String>(sessionId);
    map['track_id'] = Variable<String>(trackId);
    map['epoch_id'] = Variable<String>(epochId);
    map['start_frame'] = Variable<int>(startFrame);
    map['state'] = Variable<String>(state);
    if (!nullToAbsent || reason != null) {
      map['reason'] = Variable<String>(reason);
    }
    return map;
  }

  TrackRunsCompanion toCompanion(bool nullToAbsent) {
    return TrackRunsCompanion(
      sessionId: Value(sessionId),
      trackId: Value(trackId),
      epochId: Value(epochId),
      startFrame: Value(startFrame),
      state: Value(state),
      reason: reason == null && nullToAbsent
          ? const Value.absent()
          : Value(reason),
    );
  }

  factory TrackRun.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TrackRun(
      sessionId: serializer.fromJson<String>(json['session_id']),
      trackId: serializer.fromJson<String>(json['track_id']),
      epochId: serializer.fromJson<String>(json['epoch_id']),
      startFrame: serializer.fromJson<int>(json['start_frame']),
      state: serializer.fromJson<String>(json['state']),
      reason: serializer.fromJson<String?>(json['reason']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'session_id': serializer.toJson<String>(sessionId),
      'track_id': serializer.toJson<String>(trackId),
      'epoch_id': serializer.toJson<String>(epochId),
      'start_frame': serializer.toJson<int>(startFrame),
      'state': serializer.toJson<String>(state),
      'reason': serializer.toJson<String?>(reason),
    };
  }

  TrackRun copyWith({
    String? sessionId,
    String? trackId,
    String? epochId,
    int? startFrame,
    String? state,
    Value<String?> reason = const Value.absent(),
  }) => TrackRun(
    sessionId: sessionId ?? this.sessionId,
    trackId: trackId ?? this.trackId,
    epochId: epochId ?? this.epochId,
    startFrame: startFrame ?? this.startFrame,
    state: state ?? this.state,
    reason: reason.present ? reason.value : this.reason,
  );
  TrackRun copyWithCompanion(TrackRunsCompanion data) {
    return TrackRun(
      sessionId: data.sessionId.present ? data.sessionId.value : this.sessionId,
      trackId: data.trackId.present ? data.trackId.value : this.trackId,
      epochId: data.epochId.present ? data.epochId.value : this.epochId,
      startFrame: data.startFrame.present
          ? data.startFrame.value
          : this.startFrame,
      state: data.state.present ? data.state.value : this.state,
      reason: data.reason.present ? data.reason.value : this.reason,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TrackRun(')
          ..write('sessionId: $sessionId, ')
          ..write('trackId: $trackId, ')
          ..write('epochId: $epochId, ')
          ..write('startFrame: $startFrame, ')
          ..write('state: $state, ')
          ..write('reason: $reason')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(sessionId, trackId, epochId, startFrame, state, reason);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TrackRun &&
          other.sessionId == this.sessionId &&
          other.trackId == this.trackId &&
          other.epochId == this.epochId &&
          other.startFrame == this.startFrame &&
          other.state == this.state &&
          other.reason == this.reason);
}

class TrackRunsCompanion extends UpdateCompanion<TrackRun> {
  final Value<String> sessionId;
  final Value<String> trackId;
  final Value<String> epochId;
  final Value<int> startFrame;
  final Value<String> state;
  final Value<String?> reason;
  final Value<int> rowid;
  const TrackRunsCompanion({
    this.sessionId = const Value.absent(),
    this.trackId = const Value.absent(),
    this.epochId = const Value.absent(),
    this.startFrame = const Value.absent(),
    this.state = const Value.absent(),
    this.reason = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  TrackRunsCompanion.insert({
    required String sessionId,
    required String trackId,
    required String epochId,
    required int startFrame,
    required String state,
    this.reason = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : sessionId = Value(sessionId),
       trackId = Value(trackId),
       epochId = Value(epochId),
       startFrame = Value(startFrame),
       state = Value(state);
  static Insertable<TrackRun> custom({
    Expression<String>? sessionId,
    Expression<String>? trackId,
    Expression<String>? epochId,
    Expression<int>? startFrame,
    Expression<String>? state,
    Expression<String>? reason,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (sessionId != null) 'session_id': sessionId,
      if (trackId != null) 'track_id': trackId,
      if (epochId != null) 'epoch_id': epochId,
      if (startFrame != null) 'start_frame': startFrame,
      if (state != null) 'state': state,
      if (reason != null) 'reason': reason,
      if (rowid != null) 'rowid': rowid,
    });
  }

  TrackRunsCompanion copyWith({
    Value<String>? sessionId,
    Value<String>? trackId,
    Value<String>? epochId,
    Value<int>? startFrame,
    Value<String>? state,
    Value<String?>? reason,
    Value<int>? rowid,
  }) {
    return TrackRunsCompanion(
      sessionId: sessionId ?? this.sessionId,
      trackId: trackId ?? this.trackId,
      epochId: epochId ?? this.epochId,
      startFrame: startFrame ?? this.startFrame,
      state: state ?? this.state,
      reason: reason ?? this.reason,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (sessionId.present) {
      map['session_id'] = Variable<String>(sessionId.value);
    }
    if (trackId.present) {
      map['track_id'] = Variable<String>(trackId.value);
    }
    if (epochId.present) {
      map['epoch_id'] = Variable<String>(epochId.value);
    }
    if (startFrame.present) {
      map['start_frame'] = Variable<int>(startFrame.value);
    }
    if (state.present) {
      map['state'] = Variable<String>(state.value);
    }
    if (reason.present) {
      map['reason'] = Variable<String>(reason.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TrackRunsCompanion(')
          ..write('sessionId: $sessionId, ')
          ..write('trackId: $trackId, ')
          ..write('epochId: $epochId, ')
          ..write('startFrame: $startFrame, ')
          ..write('state: $state, ')
          ..write('reason: $reason, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$MediaDatabase extends GeneratedDatabase {
  _$MediaDatabase(QueryExecutor e) : super(e);
  $MediaDatabaseManager get managers => $MediaDatabaseManager(this);
  late final Assets assets = Assets(this);
  late final TrackRuns trackRuns = TrackRuns(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [assets, trackRuns];
}

typedef $AssetsCreateCompanionBuilder =
    AssetsCompanion Function({
      required String identity,
      required String relativePath,
      required String metadata,
      required String state,
      Value<int?> frames,
      Value<String?> digest,
      Value<int> rowid,
    });
typedef $AssetsUpdateCompanionBuilder =
    AssetsCompanion Function({
      Value<String> identity,
      Value<String> relativePath,
      Value<String> metadata,
      Value<String> state,
      Value<int?> frames,
      Value<String?> digest,
      Value<int> rowid,
    });

class $AssetsFilterComposer extends Composer<_$MediaDatabase, Assets> {
  $AssetsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get identity => $composableBuilder(
    column: $table.identity,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get relativePath => $composableBuilder(
    column: $table.relativePath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get metadata => $composableBuilder(
    column: $table.metadata,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get frames => $composableBuilder(
    column: $table.frames,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get digest => $composableBuilder(
    column: $table.digest,
    builder: (column) => ColumnFilters(column),
  );
}

class $AssetsOrderingComposer extends Composer<_$MediaDatabase, Assets> {
  $AssetsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get identity => $composableBuilder(
    column: $table.identity,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get relativePath => $composableBuilder(
    column: $table.relativePath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get metadata => $composableBuilder(
    column: $table.metadata,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get frames => $composableBuilder(
    column: $table.frames,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get digest => $composableBuilder(
    column: $table.digest,
    builder: (column) => ColumnOrderings(column),
  );
}

class $AssetsAnnotationComposer extends Composer<_$MediaDatabase, Assets> {
  $AssetsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get identity =>
      $composableBuilder(column: $table.identity, builder: (column) => column);

  GeneratedColumn<String> get relativePath => $composableBuilder(
    column: $table.relativePath,
    builder: (column) => column,
  );

  GeneratedColumn<String> get metadata =>
      $composableBuilder(column: $table.metadata, builder: (column) => column);

  GeneratedColumn<String> get state =>
      $composableBuilder(column: $table.state, builder: (column) => column);

  GeneratedColumn<int> get frames =>
      $composableBuilder(column: $table.frames, builder: (column) => column);

  GeneratedColumn<String> get digest =>
      $composableBuilder(column: $table.digest, builder: (column) => column);
}

class $AssetsTableManager
    extends
        RootTableManager<
          _$MediaDatabase,
          Assets,
          Asset,
          $AssetsFilterComposer,
          $AssetsOrderingComposer,
          $AssetsAnnotationComposer,
          $AssetsCreateCompanionBuilder,
          $AssetsUpdateCompanionBuilder,
          (Asset, BaseReferences<_$MediaDatabase, Assets, Asset>),
          Asset,
          PrefetchHooks Function()
        > {
  $AssetsTableManager(_$MediaDatabase db, Assets table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $AssetsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $AssetsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $AssetsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> identity = const Value.absent(),
                Value<String> relativePath = const Value.absent(),
                Value<String> metadata = const Value.absent(),
                Value<String> state = const Value.absent(),
                Value<int?> frames = const Value.absent(),
                Value<String?> digest = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AssetsCompanion(
                identity: identity,
                relativePath: relativePath,
                metadata: metadata,
                state: state,
                frames: frames,
                digest: digest,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String identity,
                required String relativePath,
                required String metadata,
                required String state,
                Value<int?> frames = const Value.absent(),
                Value<String?> digest = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AssetsCompanion.insert(
                identity: identity,
                relativePath: relativePath,
                metadata: metadata,
                state: state,
                frames: frames,
                digest: digest,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<Assets, Asset>(table),
                  BaseReferences<_$MediaDatabase, Assets, Asset>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $AssetsProcessedTableManager =
    ProcessedTableManager<
      _$MediaDatabase,
      Assets,
      Asset,
      $AssetsFilterComposer,
      $AssetsOrderingComposer,
      $AssetsAnnotationComposer,
      $AssetsCreateCompanionBuilder,
      $AssetsUpdateCompanionBuilder,
      (Asset, BaseReferences<_$MediaDatabase, Assets, Asset>),
      Asset,
      PrefetchHooks Function()
    >;
typedef $TrackRunsCreateCompanionBuilder =
    TrackRunsCompanion Function({
      required String sessionId,
      required String trackId,
      required String epochId,
      required int startFrame,
      required String state,
      Value<String?> reason,
      Value<int> rowid,
    });
typedef $TrackRunsUpdateCompanionBuilder =
    TrackRunsCompanion Function({
      Value<String> sessionId,
      Value<String> trackId,
      Value<String> epochId,
      Value<int> startFrame,
      Value<String> state,
      Value<String?> reason,
      Value<int> rowid,
    });

class $TrackRunsFilterComposer extends Composer<_$MediaDatabase, TrackRuns> {
  $TrackRunsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get sessionId => $composableBuilder(
    column: $table.sessionId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get trackId => $composableBuilder(
    column: $table.trackId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get epochId => $composableBuilder(
    column: $table.epochId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get startFrame => $composableBuilder(
    column: $table.startFrame,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get reason => $composableBuilder(
    column: $table.reason,
    builder: (column) => ColumnFilters(column),
  );
}

class $TrackRunsOrderingComposer extends Composer<_$MediaDatabase, TrackRuns> {
  $TrackRunsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get sessionId => $composableBuilder(
    column: $table.sessionId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get trackId => $composableBuilder(
    column: $table.trackId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get epochId => $composableBuilder(
    column: $table.epochId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get startFrame => $composableBuilder(
    column: $table.startFrame,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get reason => $composableBuilder(
    column: $table.reason,
    builder: (column) => ColumnOrderings(column),
  );
}

class $TrackRunsAnnotationComposer
    extends Composer<_$MediaDatabase, TrackRuns> {
  $TrackRunsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get sessionId =>
      $composableBuilder(column: $table.sessionId, builder: (column) => column);

  GeneratedColumn<String> get trackId =>
      $composableBuilder(column: $table.trackId, builder: (column) => column);

  GeneratedColumn<String> get epochId =>
      $composableBuilder(column: $table.epochId, builder: (column) => column);

  GeneratedColumn<int> get startFrame => $composableBuilder(
    column: $table.startFrame,
    builder: (column) => column,
  );

  GeneratedColumn<String> get state =>
      $composableBuilder(column: $table.state, builder: (column) => column);

  GeneratedColumn<String> get reason =>
      $composableBuilder(column: $table.reason, builder: (column) => column);
}

class $TrackRunsTableManager
    extends
        RootTableManager<
          _$MediaDatabase,
          TrackRuns,
          TrackRun,
          $TrackRunsFilterComposer,
          $TrackRunsOrderingComposer,
          $TrackRunsAnnotationComposer,
          $TrackRunsCreateCompanionBuilder,
          $TrackRunsUpdateCompanionBuilder,
          (TrackRun, BaseReferences<_$MediaDatabase, TrackRuns, TrackRun>),
          TrackRun,
          PrefetchHooks Function()
        > {
  $TrackRunsTableManager(_$MediaDatabase db, TrackRuns table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $TrackRunsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $TrackRunsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $TrackRunsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> sessionId = const Value.absent(),
                Value<String> trackId = const Value.absent(),
                Value<String> epochId = const Value.absent(),
                Value<int> startFrame = const Value.absent(),
                Value<String> state = const Value.absent(),
                Value<String?> reason = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TrackRunsCompanion(
                sessionId: sessionId,
                trackId: trackId,
                epochId: epochId,
                startFrame: startFrame,
                state: state,
                reason: reason,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String sessionId,
                required String trackId,
                required String epochId,
                required int startFrame,
                required String state,
                Value<String?> reason = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TrackRunsCompanion.insert(
                sessionId: sessionId,
                trackId: trackId,
                epochId: epochId,
                startFrame: startFrame,
                state: state,
                reason: reason,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<TrackRuns, TrackRun>(table),
                  BaseReferences<_$MediaDatabase, TrackRuns, TrackRun>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $TrackRunsProcessedTableManager =
    ProcessedTableManager<
      _$MediaDatabase,
      TrackRuns,
      TrackRun,
      $TrackRunsFilterComposer,
      $TrackRunsOrderingComposer,
      $TrackRunsAnnotationComposer,
      $TrackRunsCreateCompanionBuilder,
      $TrackRunsUpdateCompanionBuilder,
      (TrackRun, BaseReferences<_$MediaDatabase, TrackRuns, TrackRun>),
      TrackRun,
      PrefetchHooks Function()
    >;

class $MediaDatabaseManager {
  final _$MediaDatabase _db;
  $MediaDatabaseManager(this._db);
  $AssetsTableManager get assets => $AssetsTableManager(_db, _db.assets);
  $TrackRunsTableManager get trackRuns =>
      $TrackRunsTableManager(_db, _db.trackRuns);
}
