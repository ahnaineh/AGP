// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'database.dart';

// ignore_for_file: type=lint
class StoreMeta extends Table with TableInfo<StoreMeta, StoreMetaData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  StoreMeta(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'NOT NULL PRIMARY KEY CHECK (id = 1)',
  );
  static const VerificationMeta _sequenceMeta = const VerificationMeta(
    'sequence',
  );
  late final GeneratedColumn<int> sequence = GeneratedColumn<int>(
    'sequence',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'NOT NULL DEFAULT 0 CHECK (sequence >= 0)',
    defaultValue: const CustomExpression('0'),
  );
  static const VerificationMeta _policyVersionMeta = const VerificationMeta(
    'policyVersion',
  );
  late final GeneratedColumn<int> policyVersion = GeneratedColumn<int>(
    'policy_version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'NOT NULL DEFAULT 1 CHECK (policy_version > 0)',
    defaultValue: const CustomExpression('1'),
  );
  @override
  List<GeneratedColumn> get $columns => [id, sequence, policyVersion];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'store_meta';
  @override
  VerificationContext validateIntegrity(
    Insertable<StoreMetaData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('sequence')) {
      context.handle(
        _sequenceMeta,
        sequence.isAcceptableOrUnknown(data['sequence']!, _sequenceMeta),
      );
    }
    if (data.containsKey('policy_version')) {
      context.handle(
        _policyVersionMeta,
        policyVersion.isAcceptableOrUnknown(
          data['policy_version']!,
          _policyVersionMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  StoreMetaData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return StoreMetaData(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      sequence: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}sequence'],
      )!,
      policyVersion: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}policy_version'],
      )!,
    );
  }

  @override
  StoreMeta createAlias(String alias) {
    return StoreMeta(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
}

class StoreMetaData extends DataClass implements Insertable<StoreMetaData> {
  final int id;
  final int sequence;
  final int policyVersion;
  const StoreMetaData({
    required this.id,
    required this.sequence,
    required this.policyVersion,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['sequence'] = Variable<int>(sequence);
    map['policy_version'] = Variable<int>(policyVersion);
    return map;
  }

  StoreMetaCompanion toCompanion(bool nullToAbsent) {
    return StoreMetaCompanion(
      id: Value(id),
      sequence: Value(sequence),
      policyVersion: Value(policyVersion),
    );
  }

  factory StoreMetaData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return StoreMetaData(
      id: serializer.fromJson<int>(json['id']),
      sequence: serializer.fromJson<int>(json['sequence']),
      policyVersion: serializer.fromJson<int>(json['policy_version']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'sequence': serializer.toJson<int>(sequence),
      'policy_version': serializer.toJson<int>(policyVersion),
    };
  }

  StoreMetaData copyWith({int? id, int? sequence, int? policyVersion}) =>
      StoreMetaData(
        id: id ?? this.id,
        sequence: sequence ?? this.sequence,
        policyVersion: policyVersion ?? this.policyVersion,
      );
  StoreMetaData copyWithCompanion(StoreMetaCompanion data) {
    return StoreMetaData(
      id: data.id.present ? data.id.value : this.id,
      sequence: data.sequence.present ? data.sequence.value : this.sequence,
      policyVersion: data.policyVersion.present
          ? data.policyVersion.value
          : this.policyVersion,
    );
  }

  @override
  String toString() {
    return (StringBuffer('StoreMetaData(')
          ..write('id: $id, ')
          ..write('sequence: $sequence, ')
          ..write('policyVersion: $policyVersion')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, sequence, policyVersion);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is StoreMetaData &&
          other.id == this.id &&
          other.sequence == this.sequence &&
          other.policyVersion == this.policyVersion);
}

class StoreMetaCompanion extends UpdateCompanion<StoreMetaData> {
  final Value<int> id;
  final Value<int> sequence;
  final Value<int> policyVersion;
  const StoreMetaCompanion({
    this.id = const Value.absent(),
    this.sequence = const Value.absent(),
    this.policyVersion = const Value.absent(),
  });
  StoreMetaCompanion.insert({
    this.id = const Value.absent(),
    this.sequence = const Value.absent(),
    this.policyVersion = const Value.absent(),
  });
  static Insertable<StoreMetaData> custom({
    Expression<int>? id,
    Expression<int>? sequence,
    Expression<int>? policyVersion,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (sequence != null) 'sequence': sequence,
      if (policyVersion != null) 'policy_version': policyVersion,
    });
  }

  StoreMetaCompanion copyWith({
    Value<int>? id,
    Value<int>? sequence,
    Value<int>? policyVersion,
  }) {
    return StoreMetaCompanion(
      id: id ?? this.id,
      sequence: sequence ?? this.sequence,
      policyVersion: policyVersion ?? this.policyVersion,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (sequence.present) {
      map['sequence'] = Variable<int>(sequence.value);
    }
    if (policyVersion.present) {
      map['policy_version'] = Variable<int>(policyVersion.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('StoreMetaCompanion(')
          ..write('id: $id, ')
          ..write('sequence: $sequence, ')
          ..write('policyVersion: $policyVersion')
          ..write(')'))
        .toString();
  }
}

class MeetingRecords extends Table
    with TableInfo<MeetingRecords, MeetingRecord> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  MeetingRecords(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL PRIMARY KEY',
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [id, payload];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'meeting_records';
  @override
  VerificationContext validateIntegrity(
    Insertable<MeetingRecord> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  MeetingRecord map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return MeetingRecord(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload'],
      )!,
    );
  }

  @override
  MeetingRecords createAlias(String alias) {
    return MeetingRecords(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
}

class MeetingRecord extends DataClass implements Insertable<MeetingRecord> {
  final String id;
  final String payload;
  const MeetingRecord({required this.id, required this.payload});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['payload'] = Variable<String>(payload);
    return map;
  }

  MeetingRecordsCompanion toCompanion(bool nullToAbsent) {
    return MeetingRecordsCompanion(id: Value(id), payload: Value(payload));
  }

  factory MeetingRecord.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return MeetingRecord(
      id: serializer.fromJson<String>(json['id']),
      payload: serializer.fromJson<String>(json['payload']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'payload': serializer.toJson<String>(payload),
    };
  }

  MeetingRecord copyWith({String? id, String? payload}) =>
      MeetingRecord(id: id ?? this.id, payload: payload ?? this.payload);
  MeetingRecord copyWithCompanion(MeetingRecordsCompanion data) {
    return MeetingRecord(
      id: data.id.present ? data.id.value : this.id,
      payload: data.payload.present ? data.payload.value : this.payload,
    );
  }

  @override
  String toString() {
    return (StringBuffer('MeetingRecord(')
          ..write('id: $id, ')
          ..write('payload: $payload')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, payload);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MeetingRecord &&
          other.id == this.id &&
          other.payload == this.payload);
}

class MeetingRecordsCompanion extends UpdateCompanion<MeetingRecord> {
  final Value<String> id;
  final Value<String> payload;
  final Value<int> rowid;
  const MeetingRecordsCompanion({
    this.id = const Value.absent(),
    this.payload = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  MeetingRecordsCompanion.insert({
    required String id,
    required String payload,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       payload = Value(payload);
  static Insertable<MeetingRecord> custom({
    Expression<String>? id,
    Expression<String>? payload,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (payload != null) 'payload': payload,
      if (rowid != null) 'rowid': rowid,
    });
  }

  MeetingRecordsCompanion copyWith({
    Value<String>? id,
    Value<String>? payload,
    Value<int>? rowid,
  }) {
    return MeetingRecordsCompanion(
      id: id ?? this.id,
      payload: payload ?? this.payload,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MeetingRecordsCompanion(')
          ..write('id: $id, ')
          ..write('payload: $payload, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class SourceHeads extends Table with TableInfo<SourceHeads, SourceHead> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  SourceHeads(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL PRIMARY KEY',
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _meetingIdMeta = const VerificationMeta(
    'meetingId',
  );
  late final GeneratedColumn<String> meetingId = GeneratedColumn<String>(
    'meeting_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: 'REFERENCES meeting_records(id)',
  );
  static const VerificationMeta _revisionMeta = const VerificationMeta(
    'revision',
  );
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
    'revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (revision > 0)',
  );
  static const VerificationMeta _generationMeta = const VerificationMeta(
    'generation',
  );
  late final GeneratedColumn<int> generation = GeneratedColumn<int>(
    'generation',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (generation > 0)',
  );
  static const VerificationMeta _stateMeta = const VerificationMeta('state');
  late final GeneratedColumn<String> state = GeneratedColumn<String>(
    'state',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints:
        'NOT NULL CHECK (state IN (\'active\', \'excluded\', \'deleted\'))',
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    kind,
    meetingId,
    revision,
    generation,
    state,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'source_heads';
  @override
  VerificationContext validateIntegrity(
    Insertable<SourceHead> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('meeting_id')) {
      context.handle(
        _meetingIdMeta,
        meetingId.isAcceptableOrUnknown(data['meeting_id']!, _meetingIdMeta),
      );
    }
    if (data.containsKey('revision')) {
      context.handle(
        _revisionMeta,
        revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta),
      );
    } else if (isInserting) {
      context.missing(_revisionMeta);
    }
    if (data.containsKey('generation')) {
      context.handle(
        _generationMeta,
        generation.isAcceptableOrUnknown(data['generation']!, _generationMeta),
      );
    } else if (isInserting) {
      context.missing(_generationMeta);
    }
    if (data.containsKey('state')) {
      context.handle(
        _stateMeta,
        state.isAcceptableOrUnknown(data['state']!, _stateMeta),
      );
    } else if (isInserting) {
      context.missing(_stateMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SourceHead map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SourceHead(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      meetingId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}meeting_id'],
      ),
      revision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}revision'],
      )!,
      generation: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}generation'],
      )!,
      state: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}state'],
      )!,
    );
  }

  @override
  SourceHeads createAlias(String alias) {
    return SourceHeads(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
}

class SourceHead extends DataClass implements Insertable<SourceHead> {
  final String id;
  final String kind;
  final String? meetingId;
  final int revision;
  final int generation;
  final String state;
  const SourceHead({
    required this.id,
    required this.kind,
    this.meetingId,
    required this.revision,
    required this.generation,
    required this.state,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['kind'] = Variable<String>(kind);
    if (!nullToAbsent || meetingId != null) {
      map['meeting_id'] = Variable<String>(meetingId);
    }
    map['revision'] = Variable<int>(revision);
    map['generation'] = Variable<int>(generation);
    map['state'] = Variable<String>(state);
    return map;
  }

  SourceHeadsCompanion toCompanion(bool nullToAbsent) {
    return SourceHeadsCompanion(
      id: Value(id),
      kind: Value(kind),
      meetingId: meetingId == null && nullToAbsent
          ? const Value.absent()
          : Value(meetingId),
      revision: Value(revision),
      generation: Value(generation),
      state: Value(state),
    );
  }

  factory SourceHead.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SourceHead(
      id: serializer.fromJson<String>(json['id']),
      kind: serializer.fromJson<String>(json['kind']),
      meetingId: serializer.fromJson<String?>(json['meeting_id']),
      revision: serializer.fromJson<int>(json['revision']),
      generation: serializer.fromJson<int>(json['generation']),
      state: serializer.fromJson<String>(json['state']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'kind': serializer.toJson<String>(kind),
      'meeting_id': serializer.toJson<String?>(meetingId),
      'revision': serializer.toJson<int>(revision),
      'generation': serializer.toJson<int>(generation),
      'state': serializer.toJson<String>(state),
    };
  }

  SourceHead copyWith({
    String? id,
    String? kind,
    Value<String?> meetingId = const Value.absent(),
    int? revision,
    int? generation,
    String? state,
  }) => SourceHead(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    meetingId: meetingId.present ? meetingId.value : this.meetingId,
    revision: revision ?? this.revision,
    generation: generation ?? this.generation,
    state: state ?? this.state,
  );
  SourceHead copyWithCompanion(SourceHeadsCompanion data) {
    return SourceHead(
      id: data.id.present ? data.id.value : this.id,
      kind: data.kind.present ? data.kind.value : this.kind,
      meetingId: data.meetingId.present ? data.meetingId.value : this.meetingId,
      revision: data.revision.present ? data.revision.value : this.revision,
      generation: data.generation.present
          ? data.generation.value
          : this.generation,
      state: data.state.present ? data.state.value : this.state,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SourceHead(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('meetingId: $meetingId, ')
          ..write('revision: $revision, ')
          ..write('generation: $generation, ')
          ..write('state: $state')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, kind, meetingId, revision, generation, state);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SourceHead &&
          other.id == this.id &&
          other.kind == this.kind &&
          other.meetingId == this.meetingId &&
          other.revision == this.revision &&
          other.generation == this.generation &&
          other.state == this.state);
}

class SourceHeadsCompanion extends UpdateCompanion<SourceHead> {
  final Value<String> id;
  final Value<String> kind;
  final Value<String?> meetingId;
  final Value<int> revision;
  final Value<int> generation;
  final Value<String> state;
  final Value<int> rowid;
  const SourceHeadsCompanion({
    this.id = const Value.absent(),
    this.kind = const Value.absent(),
    this.meetingId = const Value.absent(),
    this.revision = const Value.absent(),
    this.generation = const Value.absent(),
    this.state = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SourceHeadsCompanion.insert({
    required String id,
    required String kind,
    this.meetingId = const Value.absent(),
    required int revision,
    required int generation,
    required String state,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       kind = Value(kind),
       revision = Value(revision),
       generation = Value(generation),
       state = Value(state);
  static Insertable<SourceHead> custom({
    Expression<String>? id,
    Expression<String>? kind,
    Expression<String>? meetingId,
    Expression<int>? revision,
    Expression<int>? generation,
    Expression<String>? state,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (kind != null) 'kind': kind,
      if (meetingId != null) 'meeting_id': meetingId,
      if (revision != null) 'revision': revision,
      if (generation != null) 'generation': generation,
      if (state != null) 'state': state,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SourceHeadsCompanion copyWith({
    Value<String>? id,
    Value<String>? kind,
    Value<String?>? meetingId,
    Value<int>? revision,
    Value<int>? generation,
    Value<String>? state,
    Value<int>? rowid,
  }) {
    return SourceHeadsCompanion(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      meetingId: meetingId ?? this.meetingId,
      revision: revision ?? this.revision,
      generation: generation ?? this.generation,
      state: state ?? this.state,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (meetingId.present) {
      map['meeting_id'] = Variable<String>(meetingId.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (generation.present) {
      map['generation'] = Variable<int>(generation.value);
    }
    if (state.present) {
      map['state'] = Variable<String>(state.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SourceHeadsCompanion(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('meetingId: $meetingId, ')
          ..write('revision: $revision, ')
          ..write('generation: $generation, ')
          ..write('state: $state, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class SourceVersions extends Table
    with TableInfo<SourceVersions, SourceVersion> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  SourceVersions(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _sourceIdMeta = const VerificationMeta(
    'sourceId',
  );
  late final GeneratedColumn<String> sourceId = GeneratedColumn<String>(
    'source_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL REFERENCES source_heads(id)',
  );
  static const VerificationMeta _revisionMeta = const VerificationMeta(
    'revision',
  );
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
    'revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (revision > 0)',
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _payloadHashMeta = const VerificationMeta(
    'payloadHash',
  );
  late final GeneratedColumn<String> payloadHash = GeneratedColumn<String>(
    'payload_hash',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _contentMeta = const VerificationMeta(
    'content',
  );
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
    'content',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _recordedAtMeta = const VerificationMeta(
    'recordedAt',
  );
  late final GeneratedColumn<int> recordedAt = GeneratedColumn<int>(
    'recorded_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _acceptedAtMeta = const VerificationMeta(
    'acceptedAt',
  );
  late final GeneratedColumn<int> acceptedAt = GeneratedColumn<int>(
    'accepted_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _commitSequenceMeta = const VerificationMeta(
    'commitSequence',
  );
  late final GeneratedColumn<int> commitSequence = GeneratedColumn<int>(
    'commit_sequence',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [
    sourceId,
    revision,
    payload,
    payloadHash,
    content,
    recordedAt,
    acceptedAt,
    commitSequence,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'source_versions';
  @override
  VerificationContext validateIntegrity(
    Insertable<SourceVersion> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('source_id')) {
      context.handle(
        _sourceIdMeta,
        sourceId.isAcceptableOrUnknown(data['source_id']!, _sourceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceIdMeta);
    }
    if (data.containsKey('revision')) {
      context.handle(
        _revisionMeta,
        revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta),
      );
    } else if (isInserting) {
      context.missing(_revisionMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadMeta);
    }
    if (data.containsKey('payload_hash')) {
      context.handle(
        _payloadHashMeta,
        payloadHash.isAcceptableOrUnknown(
          data['payload_hash']!,
          _payloadHashMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_payloadHashMeta);
    }
    if (data.containsKey('content')) {
      context.handle(
        _contentMeta,
        content.isAcceptableOrUnknown(data['content']!, _contentMeta),
      );
    } else if (isInserting) {
      context.missing(_contentMeta);
    }
    if (data.containsKey('recorded_at')) {
      context.handle(
        _recordedAtMeta,
        recordedAt.isAcceptableOrUnknown(data['recorded_at']!, _recordedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_recordedAtMeta);
    }
    if (data.containsKey('accepted_at')) {
      context.handle(
        _acceptedAtMeta,
        acceptedAt.isAcceptableOrUnknown(data['accepted_at']!, _acceptedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_acceptedAtMeta);
    }
    if (data.containsKey('commit_sequence')) {
      context.handle(
        _commitSequenceMeta,
        commitSequence.isAcceptableOrUnknown(
          data['commit_sequence']!,
          _commitSequenceMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_commitSequenceMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {sourceId, revision};
  @override
  SourceVersion map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SourceVersion(
      sourceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_id'],
      )!,
      revision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}revision'],
      )!,
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload'],
      )!,
      payloadHash: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload_hash'],
      )!,
      content: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}content'],
      )!,
      recordedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}recorded_at'],
      )!,
      acceptedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}accepted_at'],
      )!,
      commitSequence: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}commit_sequence'],
      )!,
    );
  }

  @override
  SourceVersions createAlias(String alias) {
    return SourceVersions(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY(source_id, revision)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class SourceVersion extends DataClass implements Insertable<SourceVersion> {
  final String sourceId;
  final int revision;
  final String payload;
  final String payloadHash;
  final String content;
  final int recordedAt;
  final int acceptedAt;
  final int commitSequence;
  const SourceVersion({
    required this.sourceId,
    required this.revision,
    required this.payload,
    required this.payloadHash,
    required this.content,
    required this.recordedAt,
    required this.acceptedAt,
    required this.commitSequence,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['source_id'] = Variable<String>(sourceId);
    map['revision'] = Variable<int>(revision);
    map['payload'] = Variable<String>(payload);
    map['payload_hash'] = Variable<String>(payloadHash);
    map['content'] = Variable<String>(content);
    map['recorded_at'] = Variable<int>(recordedAt);
    map['accepted_at'] = Variable<int>(acceptedAt);
    map['commit_sequence'] = Variable<int>(commitSequence);
    return map;
  }

  SourceVersionsCompanion toCompanion(bool nullToAbsent) {
    return SourceVersionsCompanion(
      sourceId: Value(sourceId),
      revision: Value(revision),
      payload: Value(payload),
      payloadHash: Value(payloadHash),
      content: Value(content),
      recordedAt: Value(recordedAt),
      acceptedAt: Value(acceptedAt),
      commitSequence: Value(commitSequence),
    );
  }

  factory SourceVersion.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SourceVersion(
      sourceId: serializer.fromJson<String>(json['source_id']),
      revision: serializer.fromJson<int>(json['revision']),
      payload: serializer.fromJson<String>(json['payload']),
      payloadHash: serializer.fromJson<String>(json['payload_hash']),
      content: serializer.fromJson<String>(json['content']),
      recordedAt: serializer.fromJson<int>(json['recorded_at']),
      acceptedAt: serializer.fromJson<int>(json['accepted_at']),
      commitSequence: serializer.fromJson<int>(json['commit_sequence']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'source_id': serializer.toJson<String>(sourceId),
      'revision': serializer.toJson<int>(revision),
      'payload': serializer.toJson<String>(payload),
      'payload_hash': serializer.toJson<String>(payloadHash),
      'content': serializer.toJson<String>(content),
      'recorded_at': serializer.toJson<int>(recordedAt),
      'accepted_at': serializer.toJson<int>(acceptedAt),
      'commit_sequence': serializer.toJson<int>(commitSequence),
    };
  }

  SourceVersion copyWith({
    String? sourceId,
    int? revision,
    String? payload,
    String? payloadHash,
    String? content,
    int? recordedAt,
    int? acceptedAt,
    int? commitSequence,
  }) => SourceVersion(
    sourceId: sourceId ?? this.sourceId,
    revision: revision ?? this.revision,
    payload: payload ?? this.payload,
    payloadHash: payloadHash ?? this.payloadHash,
    content: content ?? this.content,
    recordedAt: recordedAt ?? this.recordedAt,
    acceptedAt: acceptedAt ?? this.acceptedAt,
    commitSequence: commitSequence ?? this.commitSequence,
  );
  SourceVersion copyWithCompanion(SourceVersionsCompanion data) {
    return SourceVersion(
      sourceId: data.sourceId.present ? data.sourceId.value : this.sourceId,
      revision: data.revision.present ? data.revision.value : this.revision,
      payload: data.payload.present ? data.payload.value : this.payload,
      payloadHash: data.payloadHash.present
          ? data.payloadHash.value
          : this.payloadHash,
      content: data.content.present ? data.content.value : this.content,
      recordedAt: data.recordedAt.present
          ? data.recordedAt.value
          : this.recordedAt,
      acceptedAt: data.acceptedAt.present
          ? data.acceptedAt.value
          : this.acceptedAt,
      commitSequence: data.commitSequence.present
          ? data.commitSequence.value
          : this.commitSequence,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SourceVersion(')
          ..write('sourceId: $sourceId, ')
          ..write('revision: $revision, ')
          ..write('payload: $payload, ')
          ..write('payloadHash: $payloadHash, ')
          ..write('content: $content, ')
          ..write('recordedAt: $recordedAt, ')
          ..write('acceptedAt: $acceptedAt, ')
          ..write('commitSequence: $commitSequence')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    sourceId,
    revision,
    payload,
    payloadHash,
    content,
    recordedAt,
    acceptedAt,
    commitSequence,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SourceVersion &&
          other.sourceId == this.sourceId &&
          other.revision == this.revision &&
          other.payload == this.payload &&
          other.payloadHash == this.payloadHash &&
          other.content == this.content &&
          other.recordedAt == this.recordedAt &&
          other.acceptedAt == this.acceptedAt &&
          other.commitSequence == this.commitSequence);
}

class SourceVersionsCompanion extends UpdateCompanion<SourceVersion> {
  final Value<String> sourceId;
  final Value<int> revision;
  final Value<String> payload;
  final Value<String> payloadHash;
  final Value<String> content;
  final Value<int> recordedAt;
  final Value<int> acceptedAt;
  final Value<int> commitSequence;
  final Value<int> rowid;
  const SourceVersionsCompanion({
    this.sourceId = const Value.absent(),
    this.revision = const Value.absent(),
    this.payload = const Value.absent(),
    this.payloadHash = const Value.absent(),
    this.content = const Value.absent(),
    this.recordedAt = const Value.absent(),
    this.acceptedAt = const Value.absent(),
    this.commitSequence = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SourceVersionsCompanion.insert({
    required String sourceId,
    required int revision,
    required String payload,
    required String payloadHash,
    required String content,
    required int recordedAt,
    required int acceptedAt,
    required int commitSequence,
    this.rowid = const Value.absent(),
  }) : sourceId = Value(sourceId),
       revision = Value(revision),
       payload = Value(payload),
       payloadHash = Value(payloadHash),
       content = Value(content),
       recordedAt = Value(recordedAt),
       acceptedAt = Value(acceptedAt),
       commitSequence = Value(commitSequence);
  static Insertable<SourceVersion> custom({
    Expression<String>? sourceId,
    Expression<int>? revision,
    Expression<String>? payload,
    Expression<String>? payloadHash,
    Expression<String>? content,
    Expression<int>? recordedAt,
    Expression<int>? acceptedAt,
    Expression<int>? commitSequence,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (sourceId != null) 'source_id': sourceId,
      if (revision != null) 'revision': revision,
      if (payload != null) 'payload': payload,
      if (payloadHash != null) 'payload_hash': payloadHash,
      if (content != null) 'content': content,
      if (recordedAt != null) 'recorded_at': recordedAt,
      if (acceptedAt != null) 'accepted_at': acceptedAt,
      if (commitSequence != null) 'commit_sequence': commitSequence,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SourceVersionsCompanion copyWith({
    Value<String>? sourceId,
    Value<int>? revision,
    Value<String>? payload,
    Value<String>? payloadHash,
    Value<String>? content,
    Value<int>? recordedAt,
    Value<int>? acceptedAt,
    Value<int>? commitSequence,
    Value<int>? rowid,
  }) {
    return SourceVersionsCompanion(
      sourceId: sourceId ?? this.sourceId,
      revision: revision ?? this.revision,
      payload: payload ?? this.payload,
      payloadHash: payloadHash ?? this.payloadHash,
      content: content ?? this.content,
      recordedAt: recordedAt ?? this.recordedAt,
      acceptedAt: acceptedAt ?? this.acceptedAt,
      commitSequence: commitSequence ?? this.commitSequence,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (sourceId.present) {
      map['source_id'] = Variable<String>(sourceId.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (payloadHash.present) {
      map['payload_hash'] = Variable<String>(payloadHash.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (recordedAt.present) {
      map['recorded_at'] = Variable<int>(recordedAt.value);
    }
    if (acceptedAt.present) {
      map['accepted_at'] = Variable<int>(acceptedAt.value);
    }
    if (commitSequence.present) {
      map['commit_sequence'] = Variable<int>(commitSequence.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SourceVersionsCompanion(')
          ..write('sourceId: $sourceId, ')
          ..write('revision: $revision, ')
          ..write('payload: $payload, ')
          ..write('payloadHash: $payloadHash, ')
          ..write('content: $content, ')
          ..write('recordedAt: $recordedAt, ')
          ..write('acceptedAt: $acceptedAt, ')
          ..write('commitSequence: $commitSequence, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class PageHeads extends Table with TableInfo<PageHeads, PageHead> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  PageHeads(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL PRIMARY KEY',
  );
  static const VerificationMeta _revisionMeta = const VerificationMeta(
    'revision',
  );
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
    'revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (revision > 0)',
  );
  static const VerificationMeta _parentIdMeta = const VerificationMeta(
    'parentId',
  );
  late final GeneratedColumn<String> parentId = GeneratedColumn<String>(
    'parent_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints:
        'REFERENCES page_heads(id)DEFERRABLE INITIALLY DEFERRED',
  );
  @override
  List<GeneratedColumn> get $columns => [id, revision, parentId];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'page_heads';
  @override
  VerificationContext validateIntegrity(
    Insertable<PageHead> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('revision')) {
      context.handle(
        _revisionMeta,
        revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta),
      );
    } else if (isInserting) {
      context.missing(_revisionMeta);
    }
    if (data.containsKey('parent_id')) {
      context.handle(
        _parentIdMeta,
        parentId.isAcceptableOrUnknown(data['parent_id']!, _parentIdMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  PageHead map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PageHead(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      revision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}revision'],
      )!,
      parentId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}parent_id'],
      ),
    );
  }

  @override
  PageHeads createAlias(String alias) {
    return PageHeads(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
}

class PageHead extends DataClass implements Insertable<PageHead> {
  final String id;
  final int revision;
  final String? parentId;
  const PageHead({required this.id, required this.revision, this.parentId});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['revision'] = Variable<int>(revision);
    if (!nullToAbsent || parentId != null) {
      map['parent_id'] = Variable<String>(parentId);
    }
    return map;
  }

  PageHeadsCompanion toCompanion(bool nullToAbsent) {
    return PageHeadsCompanion(
      id: Value(id),
      revision: Value(revision),
      parentId: parentId == null && nullToAbsent
          ? const Value.absent()
          : Value(parentId),
    );
  }

  factory PageHead.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PageHead(
      id: serializer.fromJson<String>(json['id']),
      revision: serializer.fromJson<int>(json['revision']),
      parentId: serializer.fromJson<String?>(json['parent_id']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'revision': serializer.toJson<int>(revision),
      'parent_id': serializer.toJson<String?>(parentId),
    };
  }

  PageHead copyWith({
    String? id,
    int? revision,
    Value<String?> parentId = const Value.absent(),
  }) => PageHead(
    id: id ?? this.id,
    revision: revision ?? this.revision,
    parentId: parentId.present ? parentId.value : this.parentId,
  );
  PageHead copyWithCompanion(PageHeadsCompanion data) {
    return PageHead(
      id: data.id.present ? data.id.value : this.id,
      revision: data.revision.present ? data.revision.value : this.revision,
      parentId: data.parentId.present ? data.parentId.value : this.parentId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PageHead(')
          ..write('id: $id, ')
          ..write('revision: $revision, ')
          ..write('parentId: $parentId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, revision, parentId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PageHead &&
          other.id == this.id &&
          other.revision == this.revision &&
          other.parentId == this.parentId);
}

class PageHeadsCompanion extends UpdateCompanion<PageHead> {
  final Value<String> id;
  final Value<int> revision;
  final Value<String?> parentId;
  final Value<int> rowid;
  const PageHeadsCompanion({
    this.id = const Value.absent(),
    this.revision = const Value.absent(),
    this.parentId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PageHeadsCompanion.insert({
    required String id,
    required int revision,
    this.parentId = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       revision = Value(revision);
  static Insertable<PageHead> custom({
    Expression<String>? id,
    Expression<int>? revision,
    Expression<String>? parentId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (revision != null) 'revision': revision,
      if (parentId != null) 'parent_id': parentId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PageHeadsCompanion copyWith({
    Value<String>? id,
    Value<int>? revision,
    Value<String?>? parentId,
    Value<int>? rowid,
  }) {
    return PageHeadsCompanion(
      id: id ?? this.id,
      revision: revision ?? this.revision,
      parentId: parentId ?? this.parentId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (parentId.present) {
      map['parent_id'] = Variable<String>(parentId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PageHeadsCompanion(')
          ..write('id: $id, ')
          ..write('revision: $revision, ')
          ..write('parentId: $parentId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class PageVersions extends Table with TableInfo<PageVersions, PageVersion> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  PageVersions(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _pageIdMeta = const VerificationMeta('pageId');
  late final GeneratedColumn<String> pageId = GeneratedColumn<String>(
    'page_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL REFERENCES page_heads(id)',
  );
  static const VerificationMeta _revisionMeta = const VerificationMeta(
    'revision',
  );
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
    'revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (revision > 0)',
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _healthMeta = const VerificationMeta('health');
  late final GeneratedColumn<String> health = GeneratedColumn<String>(
    'health',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints:
        'NOT NULL CHECK (health IN (\'supported\', \'stale\', \'sourceRemoved\'))',
  );
  static const VerificationMeta _commitSequenceMeta = const VerificationMeta(
    'commitSequence',
  );
  late final GeneratedColumn<int> commitSequence = GeneratedColumn<int>(
    'commit_sequence',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [
    pageId,
    revision,
    payload,
    health,
    commitSequence,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'page_versions';
  @override
  VerificationContext validateIntegrity(
    Insertable<PageVersion> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('page_id')) {
      context.handle(
        _pageIdMeta,
        pageId.isAcceptableOrUnknown(data['page_id']!, _pageIdMeta),
      );
    } else if (isInserting) {
      context.missing(_pageIdMeta);
    }
    if (data.containsKey('revision')) {
      context.handle(
        _revisionMeta,
        revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta),
      );
    } else if (isInserting) {
      context.missing(_revisionMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    }
    if (data.containsKey('health')) {
      context.handle(
        _healthMeta,
        health.isAcceptableOrUnknown(data['health']!, _healthMeta),
      );
    } else if (isInserting) {
      context.missing(_healthMeta);
    }
    if (data.containsKey('commit_sequence')) {
      context.handle(
        _commitSequenceMeta,
        commitSequence.isAcceptableOrUnknown(
          data['commit_sequence']!,
          _commitSequenceMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_commitSequenceMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {pageId, revision};
  @override
  PageVersion map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PageVersion(
      pageId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}page_id'],
      )!,
      revision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}revision'],
      )!,
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload'],
      ),
      health: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}health'],
      )!,
      commitSequence: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}commit_sequence'],
      )!,
    );
  }

  @override
  PageVersions createAlias(String alias) {
    return PageVersions(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY(page_id, revision)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class PageVersion extends DataClass implements Insertable<PageVersion> {
  final String pageId;
  final int revision;
  final String? payload;
  final String health;
  final int commitSequence;
  const PageVersion({
    required this.pageId,
    required this.revision,
    this.payload,
    required this.health,
    required this.commitSequence,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['page_id'] = Variable<String>(pageId);
    map['revision'] = Variable<int>(revision);
    if (!nullToAbsent || payload != null) {
      map['payload'] = Variable<String>(payload);
    }
    map['health'] = Variable<String>(health);
    map['commit_sequence'] = Variable<int>(commitSequence);
    return map;
  }

  PageVersionsCompanion toCompanion(bool nullToAbsent) {
    return PageVersionsCompanion(
      pageId: Value(pageId),
      revision: Value(revision),
      payload: payload == null && nullToAbsent
          ? const Value.absent()
          : Value(payload),
      health: Value(health),
      commitSequence: Value(commitSequence),
    );
  }

  factory PageVersion.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PageVersion(
      pageId: serializer.fromJson<String>(json['page_id']),
      revision: serializer.fromJson<int>(json['revision']),
      payload: serializer.fromJson<String?>(json['payload']),
      health: serializer.fromJson<String>(json['health']),
      commitSequence: serializer.fromJson<int>(json['commit_sequence']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'page_id': serializer.toJson<String>(pageId),
      'revision': serializer.toJson<int>(revision),
      'payload': serializer.toJson<String?>(payload),
      'health': serializer.toJson<String>(health),
      'commit_sequence': serializer.toJson<int>(commitSequence),
    };
  }

  PageVersion copyWith({
    String? pageId,
    int? revision,
    Value<String?> payload = const Value.absent(),
    String? health,
    int? commitSequence,
  }) => PageVersion(
    pageId: pageId ?? this.pageId,
    revision: revision ?? this.revision,
    payload: payload.present ? payload.value : this.payload,
    health: health ?? this.health,
    commitSequence: commitSequence ?? this.commitSequence,
  );
  PageVersion copyWithCompanion(PageVersionsCompanion data) {
    return PageVersion(
      pageId: data.pageId.present ? data.pageId.value : this.pageId,
      revision: data.revision.present ? data.revision.value : this.revision,
      payload: data.payload.present ? data.payload.value : this.payload,
      health: data.health.present ? data.health.value : this.health,
      commitSequence: data.commitSequence.present
          ? data.commitSequence.value
          : this.commitSequence,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PageVersion(')
          ..write('pageId: $pageId, ')
          ..write('revision: $revision, ')
          ..write('payload: $payload, ')
          ..write('health: $health, ')
          ..write('commitSequence: $commitSequence')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(pageId, revision, payload, health, commitSequence);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PageVersion &&
          other.pageId == this.pageId &&
          other.revision == this.revision &&
          other.payload == this.payload &&
          other.health == this.health &&
          other.commitSequence == this.commitSequence);
}

class PageVersionsCompanion extends UpdateCompanion<PageVersion> {
  final Value<String> pageId;
  final Value<int> revision;
  final Value<String?> payload;
  final Value<String> health;
  final Value<int> commitSequence;
  final Value<int> rowid;
  const PageVersionsCompanion({
    this.pageId = const Value.absent(),
    this.revision = const Value.absent(),
    this.payload = const Value.absent(),
    this.health = const Value.absent(),
    this.commitSequence = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PageVersionsCompanion.insert({
    required String pageId,
    required int revision,
    this.payload = const Value.absent(),
    required String health,
    required int commitSequence,
    this.rowid = const Value.absent(),
  }) : pageId = Value(pageId),
       revision = Value(revision),
       health = Value(health),
       commitSequence = Value(commitSequence);
  static Insertable<PageVersion> custom({
    Expression<String>? pageId,
    Expression<int>? revision,
    Expression<String>? payload,
    Expression<String>? health,
    Expression<int>? commitSequence,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (pageId != null) 'page_id': pageId,
      if (revision != null) 'revision': revision,
      if (payload != null) 'payload': payload,
      if (health != null) 'health': health,
      if (commitSequence != null) 'commit_sequence': commitSequence,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PageVersionsCompanion copyWith({
    Value<String>? pageId,
    Value<int>? revision,
    Value<String?>? payload,
    Value<String>? health,
    Value<int>? commitSequence,
    Value<int>? rowid,
  }) {
    return PageVersionsCompanion(
      pageId: pageId ?? this.pageId,
      revision: revision ?? this.revision,
      payload: payload ?? this.payload,
      health: health ?? this.health,
      commitSequence: commitSequence ?? this.commitSequence,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (pageId.present) {
      map['page_id'] = Variable<String>(pageId.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (health.present) {
      map['health'] = Variable<String>(health.value);
    }
    if (commitSequence.present) {
      map['commit_sequence'] = Variable<int>(commitSequence.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PageVersionsCompanion(')
          ..write('pageId: $pageId, ')
          ..write('revision: $revision, ')
          ..write('payload: $payload, ')
          ..write('health: $health, ')
          ..write('commitSequence: $commitSequence, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class SourceDependencies extends Table
    with TableInfo<SourceDependencies, SourceDependency> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  SourceDependencies(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _pageIdMeta = const VerificationMeta('pageId');
  late final GeneratedColumn<String> pageId = GeneratedColumn<String>(
    'page_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _pageRevisionMeta = const VerificationMeta(
    'pageRevision',
  );
  late final GeneratedColumn<int> pageRevision = GeneratedColumn<int>(
    'page_revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _sourceIdMeta = const VerificationMeta(
    'sourceId',
  );
  late final GeneratedColumn<String> sourceId = GeneratedColumn<String>(
    'source_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL REFERENCES source_heads(id)',
  );
  static const VerificationMeta _sourceRevisionMeta = const VerificationMeta(
    'sourceRevision',
  );
  late final GeneratedColumn<int> sourceRevision = GeneratedColumn<int>(
    'source_revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [
    pageId,
    pageRevision,
    sourceId,
    sourceRevision,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'source_dependencies';
  @override
  VerificationContext validateIntegrity(
    Insertable<SourceDependency> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('page_id')) {
      context.handle(
        _pageIdMeta,
        pageId.isAcceptableOrUnknown(data['page_id']!, _pageIdMeta),
      );
    } else if (isInserting) {
      context.missing(_pageIdMeta);
    }
    if (data.containsKey('page_revision')) {
      context.handle(
        _pageRevisionMeta,
        pageRevision.isAcceptableOrUnknown(
          data['page_revision']!,
          _pageRevisionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_pageRevisionMeta);
    }
    if (data.containsKey('source_id')) {
      context.handle(
        _sourceIdMeta,
        sourceId.isAcceptableOrUnknown(data['source_id']!, _sourceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceIdMeta);
    }
    if (data.containsKey('source_revision')) {
      context.handle(
        _sourceRevisionMeta,
        sourceRevision.isAcceptableOrUnknown(
          data['source_revision']!,
          _sourceRevisionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_sourceRevisionMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {
    pageId,
    pageRevision,
    sourceId,
    sourceRevision,
  };
  @override
  SourceDependency map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SourceDependency(
      pageId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}page_id'],
      )!,
      pageRevision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}page_revision'],
      )!,
      sourceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_id'],
      )!,
      sourceRevision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}source_revision'],
      )!,
    );
  }

  @override
  SourceDependencies createAlias(String alias) {
    return SourceDependencies(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY(page_id, page_revision, source_id, source_revision)',
    'FOREIGN KEY(page_id, page_revision)REFERENCES page_versions(page_id, revision)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class SourceDependency extends DataClass
    implements Insertable<SourceDependency> {
  final String pageId;
  final int pageRevision;
  final String sourceId;
  final int sourceRevision;
  const SourceDependency({
    required this.pageId,
    required this.pageRevision,
    required this.sourceId,
    required this.sourceRevision,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['page_id'] = Variable<String>(pageId);
    map['page_revision'] = Variable<int>(pageRevision);
    map['source_id'] = Variable<String>(sourceId);
    map['source_revision'] = Variable<int>(sourceRevision);
    return map;
  }

  SourceDependenciesCompanion toCompanion(bool nullToAbsent) {
    return SourceDependenciesCompanion(
      pageId: Value(pageId),
      pageRevision: Value(pageRevision),
      sourceId: Value(sourceId),
      sourceRevision: Value(sourceRevision),
    );
  }

  factory SourceDependency.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SourceDependency(
      pageId: serializer.fromJson<String>(json['page_id']),
      pageRevision: serializer.fromJson<int>(json['page_revision']),
      sourceId: serializer.fromJson<String>(json['source_id']),
      sourceRevision: serializer.fromJson<int>(json['source_revision']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'page_id': serializer.toJson<String>(pageId),
      'page_revision': serializer.toJson<int>(pageRevision),
      'source_id': serializer.toJson<String>(sourceId),
      'source_revision': serializer.toJson<int>(sourceRevision),
    };
  }

  SourceDependency copyWith({
    String? pageId,
    int? pageRevision,
    String? sourceId,
    int? sourceRevision,
  }) => SourceDependency(
    pageId: pageId ?? this.pageId,
    pageRevision: pageRevision ?? this.pageRevision,
    sourceId: sourceId ?? this.sourceId,
    sourceRevision: sourceRevision ?? this.sourceRevision,
  );
  SourceDependency copyWithCompanion(SourceDependenciesCompanion data) {
    return SourceDependency(
      pageId: data.pageId.present ? data.pageId.value : this.pageId,
      pageRevision: data.pageRevision.present
          ? data.pageRevision.value
          : this.pageRevision,
      sourceId: data.sourceId.present ? data.sourceId.value : this.sourceId,
      sourceRevision: data.sourceRevision.present
          ? data.sourceRevision.value
          : this.sourceRevision,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SourceDependency(')
          ..write('pageId: $pageId, ')
          ..write('pageRevision: $pageRevision, ')
          ..write('sourceId: $sourceId, ')
          ..write('sourceRevision: $sourceRevision')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(pageId, pageRevision, sourceId, sourceRevision);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SourceDependency &&
          other.pageId == this.pageId &&
          other.pageRevision == this.pageRevision &&
          other.sourceId == this.sourceId &&
          other.sourceRevision == this.sourceRevision);
}

class SourceDependenciesCompanion extends UpdateCompanion<SourceDependency> {
  final Value<String> pageId;
  final Value<int> pageRevision;
  final Value<String> sourceId;
  final Value<int> sourceRevision;
  final Value<int> rowid;
  const SourceDependenciesCompanion({
    this.pageId = const Value.absent(),
    this.pageRevision = const Value.absent(),
    this.sourceId = const Value.absent(),
    this.sourceRevision = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SourceDependenciesCompanion.insert({
    required String pageId,
    required int pageRevision,
    required String sourceId,
    required int sourceRevision,
    this.rowid = const Value.absent(),
  }) : pageId = Value(pageId),
       pageRevision = Value(pageRevision),
       sourceId = Value(sourceId),
       sourceRevision = Value(sourceRevision);
  static Insertable<SourceDependency> custom({
    Expression<String>? pageId,
    Expression<int>? pageRevision,
    Expression<String>? sourceId,
    Expression<int>? sourceRevision,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (pageId != null) 'page_id': pageId,
      if (pageRevision != null) 'page_revision': pageRevision,
      if (sourceId != null) 'source_id': sourceId,
      if (sourceRevision != null) 'source_revision': sourceRevision,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SourceDependenciesCompanion copyWith({
    Value<String>? pageId,
    Value<int>? pageRevision,
    Value<String>? sourceId,
    Value<int>? sourceRevision,
    Value<int>? rowid,
  }) {
    return SourceDependenciesCompanion(
      pageId: pageId ?? this.pageId,
      pageRevision: pageRevision ?? this.pageRevision,
      sourceId: sourceId ?? this.sourceId,
      sourceRevision: sourceRevision ?? this.sourceRevision,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (pageId.present) {
      map['page_id'] = Variable<String>(pageId.value);
    }
    if (pageRevision.present) {
      map['page_revision'] = Variable<int>(pageRevision.value);
    }
    if (sourceId.present) {
      map['source_id'] = Variable<String>(sourceId.value);
    }
    if (sourceRevision.present) {
      map['source_revision'] = Variable<int>(sourceRevision.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SourceDependenciesCompanion(')
          ..write('pageId: $pageId, ')
          ..write('pageRevision: $pageRevision, ')
          ..write('sourceId: $sourceId, ')
          ..write('sourceRevision: $sourceRevision, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class OperationReceipts extends Table
    with TableInfo<OperationReceipts, OperationReceipt> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  OperationReceipts(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _operationIdMeta = const VerificationMeta(
    'operationId',
  );
  late final GeneratedColumn<String> operationId = GeneratedColumn<String>(
    'operation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL PRIMARY KEY',
  );
  static const VerificationMeta _requestHashMeta = const VerificationMeta(
    'requestHash',
  );
  late final GeneratedColumn<String> requestHash = GeneratedColumn<String>(
    'request_hash',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _receiptMeta = const VerificationMeta(
    'receipt',
  );
  late final GeneratedColumn<String> receipt = GeneratedColumn<String>(
    'receipt',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [operationId, requestHash, receipt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'operation_receipts';
  @override
  VerificationContext validateIntegrity(
    Insertable<OperationReceipt> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('operation_id')) {
      context.handle(
        _operationIdMeta,
        operationId.isAcceptableOrUnknown(
          data['operation_id']!,
          _operationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_operationIdMeta);
    }
    if (data.containsKey('request_hash')) {
      context.handle(
        _requestHashMeta,
        requestHash.isAcceptableOrUnknown(
          data['request_hash']!,
          _requestHashMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_requestHashMeta);
    }
    if (data.containsKey('receipt')) {
      context.handle(
        _receiptMeta,
        receipt.isAcceptableOrUnknown(data['receipt']!, _receiptMeta),
      );
    } else if (isInserting) {
      context.missing(_receiptMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {operationId};
  @override
  OperationReceipt map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return OperationReceipt(
      operationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}operation_id'],
      )!,
      requestHash: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}request_hash'],
      )!,
      receipt: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}receipt'],
      )!,
    );
  }

  @override
  OperationReceipts createAlias(String alias) {
    return OperationReceipts(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
}

class OperationReceipt extends DataClass
    implements Insertable<OperationReceipt> {
  final String operationId;
  final String requestHash;
  final String receipt;
  const OperationReceipt({
    required this.operationId,
    required this.requestHash,
    required this.receipt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['operation_id'] = Variable<String>(operationId);
    map['request_hash'] = Variable<String>(requestHash);
    map['receipt'] = Variable<String>(receipt);
    return map;
  }

  OperationReceiptsCompanion toCompanion(bool nullToAbsent) {
    return OperationReceiptsCompanion(
      operationId: Value(operationId),
      requestHash: Value(requestHash),
      receipt: Value(receipt),
    );
  }

  factory OperationReceipt.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return OperationReceipt(
      operationId: serializer.fromJson<String>(json['operation_id']),
      requestHash: serializer.fromJson<String>(json['request_hash']),
      receipt: serializer.fromJson<String>(json['receipt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'operation_id': serializer.toJson<String>(operationId),
      'request_hash': serializer.toJson<String>(requestHash),
      'receipt': serializer.toJson<String>(receipt),
    };
  }

  OperationReceipt copyWith({
    String? operationId,
    String? requestHash,
    String? receipt,
  }) => OperationReceipt(
    operationId: operationId ?? this.operationId,
    requestHash: requestHash ?? this.requestHash,
    receipt: receipt ?? this.receipt,
  );
  OperationReceipt copyWithCompanion(OperationReceiptsCompanion data) {
    return OperationReceipt(
      operationId: data.operationId.present
          ? data.operationId.value
          : this.operationId,
      requestHash: data.requestHash.present
          ? data.requestHash.value
          : this.requestHash,
      receipt: data.receipt.present ? data.receipt.value : this.receipt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('OperationReceipt(')
          ..write('operationId: $operationId, ')
          ..write('requestHash: $requestHash, ')
          ..write('receipt: $receipt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(operationId, requestHash, receipt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is OperationReceipt &&
          other.operationId == this.operationId &&
          other.requestHash == this.requestHash &&
          other.receipt == this.receipt);
}

class OperationReceiptsCompanion extends UpdateCompanion<OperationReceipt> {
  final Value<String> operationId;
  final Value<String> requestHash;
  final Value<String> receipt;
  final Value<int> rowid;
  const OperationReceiptsCompanion({
    this.operationId = const Value.absent(),
    this.requestHash = const Value.absent(),
    this.receipt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  OperationReceiptsCompanion.insert({
    required String operationId,
    required String requestHash,
    required String receipt,
    this.rowid = const Value.absent(),
  }) : operationId = Value(operationId),
       requestHash = Value(requestHash),
       receipt = Value(receipt);
  static Insertable<OperationReceipt> custom({
    Expression<String>? operationId,
    Expression<String>? requestHash,
    Expression<String>? receipt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (operationId != null) 'operation_id': operationId,
      if (requestHash != null) 'request_hash': requestHash,
      if (receipt != null) 'receipt': receipt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  OperationReceiptsCompanion copyWith({
    Value<String>? operationId,
    Value<String>? requestHash,
    Value<String>? receipt,
    Value<int>? rowid,
  }) {
    return OperationReceiptsCompanion(
      operationId: operationId ?? this.operationId,
      requestHash: requestHash ?? this.requestHash,
      receipt: receipt ?? this.receipt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (operationId.present) {
      map['operation_id'] = Variable<String>(operationId.value);
    }
    if (requestHash.present) {
      map['request_hash'] = Variable<String>(requestHash.value);
    }
    if (receipt.present) {
      map['receipt'] = Variable<String>(receipt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('OperationReceiptsCompanion(')
          ..write('operationId: $operationId, ')
          ..write('requestHash: $requestHash, ')
          ..write('receipt: $receipt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class OutboxJobs extends Table with TableInfo<OutboxJobs, OutboxJob> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  OutboxJobs(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL PRIMARY KEY',
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _targetIdMeta = const VerificationMeta(
    'targetId',
  );
  late final GeneratedColumn<String> targetId = GeneratedColumn<String>(
    'target_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _targetRevisionMeta = const VerificationMeta(
    'targetRevision',
  );
  late final GeneratedColumn<int> targetRevision = GeneratedColumn<int>(
    'target_revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _commitSequenceMeta = const VerificationMeta(
    'commitSequence',
  );
  late final GeneratedColumn<int> commitSequence = GeneratedColumn<int>(
    'commit_sequence',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints:
        'NOT NULL DEFAULT \'pending\' CHECK (status IN (\'pending\', \'leased\', \'succeeded\', \'cancelled\'))',
    defaultValue: const CustomExpression('\'pending\''),
  );
  static const VerificationMeta _leaseTokenMeta = const VerificationMeta(
    'leaseToken',
  );
  late final GeneratedColumn<int> leaseToken = GeneratedColumn<int>(
    'lease_token',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'NOT NULL DEFAULT 0',
    defaultValue: const CustomExpression('0'),
  );
  static const VerificationMeta _leaseUntilMeta = const VerificationMeta(
    'leaseUntil',
  );
  late final GeneratedColumn<int> leaseUntil = GeneratedColumn<int>(
    'lease_until',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _attemptsMeta = const VerificationMeta(
    'attempts',
  );
  late final GeneratedColumn<int> attempts = GeneratedColumn<int>(
    'attempts',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'NOT NULL DEFAULT 0',
    defaultValue: const CustomExpression('0'),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    kind,
    targetId,
    targetRevision,
    commitSequence,
    status,
    leaseToken,
    leaseUntil,
    attempts,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'outbox_jobs';
  @override
  VerificationContext validateIntegrity(
    Insertable<OutboxJob> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('target_id')) {
      context.handle(
        _targetIdMeta,
        targetId.isAcceptableOrUnknown(data['target_id']!, _targetIdMeta),
      );
    } else if (isInserting) {
      context.missing(_targetIdMeta);
    }
    if (data.containsKey('target_revision')) {
      context.handle(
        _targetRevisionMeta,
        targetRevision.isAcceptableOrUnknown(
          data['target_revision']!,
          _targetRevisionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_targetRevisionMeta);
    }
    if (data.containsKey('commit_sequence')) {
      context.handle(
        _commitSequenceMeta,
        commitSequence.isAcceptableOrUnknown(
          data['commit_sequence']!,
          _commitSequenceMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_commitSequenceMeta);
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    }
    if (data.containsKey('lease_token')) {
      context.handle(
        _leaseTokenMeta,
        leaseToken.isAcceptableOrUnknown(data['lease_token']!, _leaseTokenMeta),
      );
    }
    if (data.containsKey('lease_until')) {
      context.handle(
        _leaseUntilMeta,
        leaseUntil.isAcceptableOrUnknown(data['lease_until']!, _leaseUntilMeta),
      );
    }
    if (data.containsKey('attempts')) {
      context.handle(
        _attemptsMeta,
        attempts.isAcceptableOrUnknown(data['attempts']!, _attemptsMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  OutboxJob map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return OutboxJob(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      targetId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}target_id'],
      )!,
      targetRevision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}target_revision'],
      )!,
      commitSequence: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}commit_sequence'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      leaseToken: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}lease_token'],
      )!,
      leaseUntil: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}lease_until'],
      ),
      attempts: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}attempts'],
      )!,
    );
  }

  @override
  OutboxJobs createAlias(String alias) {
    return OutboxJobs(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
}

class OutboxJob extends DataClass implements Insertable<OutboxJob> {
  final String id;
  final String kind;
  final String targetId;
  final int targetRevision;
  final int commitSequence;
  final String status;
  final int leaseToken;
  final int? leaseUntil;
  final int attempts;
  const OutboxJob({
    required this.id,
    required this.kind,
    required this.targetId,
    required this.targetRevision,
    required this.commitSequence,
    required this.status,
    required this.leaseToken,
    this.leaseUntil,
    required this.attempts,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['kind'] = Variable<String>(kind);
    map['target_id'] = Variable<String>(targetId);
    map['target_revision'] = Variable<int>(targetRevision);
    map['commit_sequence'] = Variable<int>(commitSequence);
    map['status'] = Variable<String>(status);
    map['lease_token'] = Variable<int>(leaseToken);
    if (!nullToAbsent || leaseUntil != null) {
      map['lease_until'] = Variable<int>(leaseUntil);
    }
    map['attempts'] = Variable<int>(attempts);
    return map;
  }

  OutboxJobsCompanion toCompanion(bool nullToAbsent) {
    return OutboxJobsCompanion(
      id: Value(id),
      kind: Value(kind),
      targetId: Value(targetId),
      targetRevision: Value(targetRevision),
      commitSequence: Value(commitSequence),
      status: Value(status),
      leaseToken: Value(leaseToken),
      leaseUntil: leaseUntil == null && nullToAbsent
          ? const Value.absent()
          : Value(leaseUntil),
      attempts: Value(attempts),
    );
  }

  factory OutboxJob.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return OutboxJob(
      id: serializer.fromJson<String>(json['id']),
      kind: serializer.fromJson<String>(json['kind']),
      targetId: serializer.fromJson<String>(json['target_id']),
      targetRevision: serializer.fromJson<int>(json['target_revision']),
      commitSequence: serializer.fromJson<int>(json['commit_sequence']),
      status: serializer.fromJson<String>(json['status']),
      leaseToken: serializer.fromJson<int>(json['lease_token']),
      leaseUntil: serializer.fromJson<int?>(json['lease_until']),
      attempts: serializer.fromJson<int>(json['attempts']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'kind': serializer.toJson<String>(kind),
      'target_id': serializer.toJson<String>(targetId),
      'target_revision': serializer.toJson<int>(targetRevision),
      'commit_sequence': serializer.toJson<int>(commitSequence),
      'status': serializer.toJson<String>(status),
      'lease_token': serializer.toJson<int>(leaseToken),
      'lease_until': serializer.toJson<int?>(leaseUntil),
      'attempts': serializer.toJson<int>(attempts),
    };
  }

  OutboxJob copyWith({
    String? id,
    String? kind,
    String? targetId,
    int? targetRevision,
    int? commitSequence,
    String? status,
    int? leaseToken,
    Value<int?> leaseUntil = const Value.absent(),
    int? attempts,
  }) => OutboxJob(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    targetId: targetId ?? this.targetId,
    targetRevision: targetRevision ?? this.targetRevision,
    commitSequence: commitSequence ?? this.commitSequence,
    status: status ?? this.status,
    leaseToken: leaseToken ?? this.leaseToken,
    leaseUntil: leaseUntil.present ? leaseUntil.value : this.leaseUntil,
    attempts: attempts ?? this.attempts,
  );
  OutboxJob copyWithCompanion(OutboxJobsCompanion data) {
    return OutboxJob(
      id: data.id.present ? data.id.value : this.id,
      kind: data.kind.present ? data.kind.value : this.kind,
      targetId: data.targetId.present ? data.targetId.value : this.targetId,
      targetRevision: data.targetRevision.present
          ? data.targetRevision.value
          : this.targetRevision,
      commitSequence: data.commitSequence.present
          ? data.commitSequence.value
          : this.commitSequence,
      status: data.status.present ? data.status.value : this.status,
      leaseToken: data.leaseToken.present
          ? data.leaseToken.value
          : this.leaseToken,
      leaseUntil: data.leaseUntil.present
          ? data.leaseUntil.value
          : this.leaseUntil,
      attempts: data.attempts.present ? data.attempts.value : this.attempts,
    );
  }

  @override
  String toString() {
    return (StringBuffer('OutboxJob(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('targetId: $targetId, ')
          ..write('targetRevision: $targetRevision, ')
          ..write('commitSequence: $commitSequence, ')
          ..write('status: $status, ')
          ..write('leaseToken: $leaseToken, ')
          ..write('leaseUntil: $leaseUntil, ')
          ..write('attempts: $attempts')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    kind,
    targetId,
    targetRevision,
    commitSequence,
    status,
    leaseToken,
    leaseUntil,
    attempts,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is OutboxJob &&
          other.id == this.id &&
          other.kind == this.kind &&
          other.targetId == this.targetId &&
          other.targetRevision == this.targetRevision &&
          other.commitSequence == this.commitSequence &&
          other.status == this.status &&
          other.leaseToken == this.leaseToken &&
          other.leaseUntil == this.leaseUntil &&
          other.attempts == this.attempts);
}

class OutboxJobsCompanion extends UpdateCompanion<OutboxJob> {
  final Value<String> id;
  final Value<String> kind;
  final Value<String> targetId;
  final Value<int> targetRevision;
  final Value<int> commitSequence;
  final Value<String> status;
  final Value<int> leaseToken;
  final Value<int?> leaseUntil;
  final Value<int> attempts;
  final Value<int> rowid;
  const OutboxJobsCompanion({
    this.id = const Value.absent(),
    this.kind = const Value.absent(),
    this.targetId = const Value.absent(),
    this.targetRevision = const Value.absent(),
    this.commitSequence = const Value.absent(),
    this.status = const Value.absent(),
    this.leaseToken = const Value.absent(),
    this.leaseUntil = const Value.absent(),
    this.attempts = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  OutboxJobsCompanion.insert({
    required String id,
    required String kind,
    required String targetId,
    required int targetRevision,
    required int commitSequence,
    this.status = const Value.absent(),
    this.leaseToken = const Value.absent(),
    this.leaseUntil = const Value.absent(),
    this.attempts = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       kind = Value(kind),
       targetId = Value(targetId),
       targetRevision = Value(targetRevision),
       commitSequence = Value(commitSequence);
  static Insertable<OutboxJob> custom({
    Expression<String>? id,
    Expression<String>? kind,
    Expression<String>? targetId,
    Expression<int>? targetRevision,
    Expression<int>? commitSequence,
    Expression<String>? status,
    Expression<int>? leaseToken,
    Expression<int>? leaseUntil,
    Expression<int>? attempts,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (kind != null) 'kind': kind,
      if (targetId != null) 'target_id': targetId,
      if (targetRevision != null) 'target_revision': targetRevision,
      if (commitSequence != null) 'commit_sequence': commitSequence,
      if (status != null) 'status': status,
      if (leaseToken != null) 'lease_token': leaseToken,
      if (leaseUntil != null) 'lease_until': leaseUntil,
      if (attempts != null) 'attempts': attempts,
      if (rowid != null) 'rowid': rowid,
    });
  }

  OutboxJobsCompanion copyWith({
    Value<String>? id,
    Value<String>? kind,
    Value<String>? targetId,
    Value<int>? targetRevision,
    Value<int>? commitSequence,
    Value<String>? status,
    Value<int>? leaseToken,
    Value<int?>? leaseUntil,
    Value<int>? attempts,
    Value<int>? rowid,
  }) {
    return OutboxJobsCompanion(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      targetId: targetId ?? this.targetId,
      targetRevision: targetRevision ?? this.targetRevision,
      commitSequence: commitSequence ?? this.commitSequence,
      status: status ?? this.status,
      leaseToken: leaseToken ?? this.leaseToken,
      leaseUntil: leaseUntil ?? this.leaseUntil,
      attempts: attempts ?? this.attempts,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (targetId.present) {
      map['target_id'] = Variable<String>(targetId.value);
    }
    if (targetRevision.present) {
      map['target_revision'] = Variable<int>(targetRevision.value);
    }
    if (commitSequence.present) {
      map['commit_sequence'] = Variable<int>(commitSequence.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (leaseToken.present) {
      map['lease_token'] = Variable<int>(leaseToken.value);
    }
    if (leaseUntil.present) {
      map['lease_until'] = Variable<int>(leaseUntil.value);
    }
    if (attempts.present) {
      map['attempts'] = Variable<int>(attempts.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('OutboxJobsCompanion(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('targetId: $targetId, ')
          ..write('targetRevision: $targetRevision, ')
          ..write('commitSequence: $commitSequence, ')
          ..write('status: $status, ')
          ..write('leaseToken: $leaseToken, ')
          ..write('leaseUntil: $leaseUntil, ')
          ..write('attempts: $attempts, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class LifecycleEvents extends Table
    with TableInfo<LifecycleEvents, LifecycleEvent> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  LifecycleEvents(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _operationIdMeta = const VerificationMeta(
    'operationId',
  );
  late final GeneratedColumn<String> operationId = GeneratedColumn<String>(
    'operation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL PRIMARY KEY',
  );
  static const VerificationMeta _sourceIdMeta = const VerificationMeta(
    'sourceId',
  );
  late final GeneratedColumn<String> sourceId = GeneratedColumn<String>(
    'source_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL REFERENCES source_heads(id)',
  );
  static const VerificationMeta _generationMeta = const VerificationMeta(
    'generation',
  );
  late final GeneratedColumn<int> generation = GeneratedColumn<int>(
    'generation',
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
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _commitSequenceMeta = const VerificationMeta(
    'commitSequence',
  );
  late final GeneratedColumn<int> commitSequence = GeneratedColumn<int>(
    'commit_sequence',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [
    operationId,
    sourceId,
    generation,
    state,
    commitSequence,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'lifecycle_events';
  @override
  VerificationContext validateIntegrity(
    Insertable<LifecycleEvent> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('operation_id')) {
      context.handle(
        _operationIdMeta,
        operationId.isAcceptableOrUnknown(
          data['operation_id']!,
          _operationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_operationIdMeta);
    }
    if (data.containsKey('source_id')) {
      context.handle(
        _sourceIdMeta,
        sourceId.isAcceptableOrUnknown(data['source_id']!, _sourceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceIdMeta);
    }
    if (data.containsKey('generation')) {
      context.handle(
        _generationMeta,
        generation.isAcceptableOrUnknown(data['generation']!, _generationMeta),
      );
    } else if (isInserting) {
      context.missing(_generationMeta);
    }
    if (data.containsKey('state')) {
      context.handle(
        _stateMeta,
        state.isAcceptableOrUnknown(data['state']!, _stateMeta),
      );
    } else if (isInserting) {
      context.missing(_stateMeta);
    }
    if (data.containsKey('commit_sequence')) {
      context.handle(
        _commitSequenceMeta,
        commitSequence.isAcceptableOrUnknown(
          data['commit_sequence']!,
          _commitSequenceMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_commitSequenceMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {operationId};
  @override
  LifecycleEvent map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LifecycleEvent(
      operationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}operation_id'],
      )!,
      sourceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_id'],
      )!,
      generation: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}generation'],
      )!,
      state: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}state'],
      )!,
      commitSequence: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}commit_sequence'],
      )!,
    );
  }

  @override
  LifecycleEvents createAlias(String alias) {
    return LifecycleEvents(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
}

class LifecycleEvent extends DataClass implements Insertable<LifecycleEvent> {
  final String operationId;
  final String sourceId;
  final int generation;
  final String state;
  final int commitSequence;
  const LifecycleEvent({
    required this.operationId,
    required this.sourceId,
    required this.generation,
    required this.state,
    required this.commitSequence,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['operation_id'] = Variable<String>(operationId);
    map['source_id'] = Variable<String>(sourceId);
    map['generation'] = Variable<int>(generation);
    map['state'] = Variable<String>(state);
    map['commit_sequence'] = Variable<int>(commitSequence);
    return map;
  }

  LifecycleEventsCompanion toCompanion(bool nullToAbsent) {
    return LifecycleEventsCompanion(
      operationId: Value(operationId),
      sourceId: Value(sourceId),
      generation: Value(generation),
      state: Value(state),
      commitSequence: Value(commitSequence),
    );
  }

  factory LifecycleEvent.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LifecycleEvent(
      operationId: serializer.fromJson<String>(json['operation_id']),
      sourceId: serializer.fromJson<String>(json['source_id']),
      generation: serializer.fromJson<int>(json['generation']),
      state: serializer.fromJson<String>(json['state']),
      commitSequence: serializer.fromJson<int>(json['commit_sequence']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'operation_id': serializer.toJson<String>(operationId),
      'source_id': serializer.toJson<String>(sourceId),
      'generation': serializer.toJson<int>(generation),
      'state': serializer.toJson<String>(state),
      'commit_sequence': serializer.toJson<int>(commitSequence),
    };
  }

  LifecycleEvent copyWith({
    String? operationId,
    String? sourceId,
    int? generation,
    String? state,
    int? commitSequence,
  }) => LifecycleEvent(
    operationId: operationId ?? this.operationId,
    sourceId: sourceId ?? this.sourceId,
    generation: generation ?? this.generation,
    state: state ?? this.state,
    commitSequence: commitSequence ?? this.commitSequence,
  );
  LifecycleEvent copyWithCompanion(LifecycleEventsCompanion data) {
    return LifecycleEvent(
      operationId: data.operationId.present
          ? data.operationId.value
          : this.operationId,
      sourceId: data.sourceId.present ? data.sourceId.value : this.sourceId,
      generation: data.generation.present
          ? data.generation.value
          : this.generation,
      state: data.state.present ? data.state.value : this.state,
      commitSequence: data.commitSequence.present
          ? data.commitSequence.value
          : this.commitSequence,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LifecycleEvent(')
          ..write('operationId: $operationId, ')
          ..write('sourceId: $sourceId, ')
          ..write('generation: $generation, ')
          ..write('state: $state, ')
          ..write('commitSequence: $commitSequence')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(operationId, sourceId, generation, state, commitSequence);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LifecycleEvent &&
          other.operationId == this.operationId &&
          other.sourceId == this.sourceId &&
          other.generation == this.generation &&
          other.state == this.state &&
          other.commitSequence == this.commitSequence);
}

class LifecycleEventsCompanion extends UpdateCompanion<LifecycleEvent> {
  final Value<String> operationId;
  final Value<String> sourceId;
  final Value<int> generation;
  final Value<String> state;
  final Value<int> commitSequence;
  final Value<int> rowid;
  const LifecycleEventsCompanion({
    this.operationId = const Value.absent(),
    this.sourceId = const Value.absent(),
    this.generation = const Value.absent(),
    this.state = const Value.absent(),
    this.commitSequence = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LifecycleEventsCompanion.insert({
    required String operationId,
    required String sourceId,
    required int generation,
    required String state,
    required int commitSequence,
    this.rowid = const Value.absent(),
  }) : operationId = Value(operationId),
       sourceId = Value(sourceId),
       generation = Value(generation),
       state = Value(state),
       commitSequence = Value(commitSequence);
  static Insertable<LifecycleEvent> custom({
    Expression<String>? operationId,
    Expression<String>? sourceId,
    Expression<int>? generation,
    Expression<String>? state,
    Expression<int>? commitSequence,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (operationId != null) 'operation_id': operationId,
      if (sourceId != null) 'source_id': sourceId,
      if (generation != null) 'generation': generation,
      if (state != null) 'state': state,
      if (commitSequence != null) 'commit_sequence': commitSequence,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LifecycleEventsCompanion copyWith({
    Value<String>? operationId,
    Value<String>? sourceId,
    Value<int>? generation,
    Value<String>? state,
    Value<int>? commitSequence,
    Value<int>? rowid,
  }) {
    return LifecycleEventsCompanion(
      operationId: operationId ?? this.operationId,
      sourceId: sourceId ?? this.sourceId,
      generation: generation ?? this.generation,
      state: state ?? this.state,
      commitSequence: commitSequence ?? this.commitSequence,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (operationId.present) {
      map['operation_id'] = Variable<String>(operationId.value);
    }
    if (sourceId.present) {
      map['source_id'] = Variable<String>(sourceId.value);
    }
    if (generation.present) {
      map['generation'] = Variable<int>(generation.value);
    }
    if (state.present) {
      map['state'] = Variable<String>(state.value);
    }
    if (commitSequence.present) {
      map['commit_sequence'] = Variable<int>(commitSequence.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LifecycleEventsCompanion(')
          ..write('operationId: $operationId, ')
          ..write('sourceId: $sourceId, ')
          ..write('generation: $generation, ')
          ..write('state: $state, ')
          ..write('commitSequence: $commitSequence, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class EmbeddingProfiles extends Table
    with TableInfo<EmbeddingProfiles, EmbeddingProfile> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  EmbeddingProfiles(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL PRIMARY KEY',
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta(
    'payload',
  );
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [id, payload];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'embedding_profiles';
  @override
  VerificationContext validateIntegrity(
    Insertable<EmbeddingProfile> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(
        _payloadMeta,
        payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  EmbeddingProfile map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return EmbeddingProfile(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      payload: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload'],
      )!,
    );
  }

  @override
  EmbeddingProfiles createAlias(String alias) {
    return EmbeddingProfiles(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
}

class EmbeddingProfile extends DataClass
    implements Insertable<EmbeddingProfile> {
  final String id;
  final String payload;
  const EmbeddingProfile({required this.id, required this.payload});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['payload'] = Variable<String>(payload);
    return map;
  }

  EmbeddingProfilesCompanion toCompanion(bool nullToAbsent) {
    return EmbeddingProfilesCompanion(id: Value(id), payload: Value(payload));
  }

  factory EmbeddingProfile.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return EmbeddingProfile(
      id: serializer.fromJson<String>(json['id']),
      payload: serializer.fromJson<String>(json['payload']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'payload': serializer.toJson<String>(payload),
    };
  }

  EmbeddingProfile copyWith({String? id, String? payload}) =>
      EmbeddingProfile(id: id ?? this.id, payload: payload ?? this.payload);
  EmbeddingProfile copyWithCompanion(EmbeddingProfilesCompanion data) {
    return EmbeddingProfile(
      id: data.id.present ? data.id.value : this.id,
      payload: data.payload.present ? data.payload.value : this.payload,
    );
  }

  @override
  String toString() {
    return (StringBuffer('EmbeddingProfile(')
          ..write('id: $id, ')
          ..write('payload: $payload')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, payload);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EmbeddingProfile &&
          other.id == this.id &&
          other.payload == this.payload);
}

class EmbeddingProfilesCompanion extends UpdateCompanion<EmbeddingProfile> {
  final Value<String> id;
  final Value<String> payload;
  final Value<int> rowid;
  const EmbeddingProfilesCompanion({
    this.id = const Value.absent(),
    this.payload = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  EmbeddingProfilesCompanion.insert({
    required String id,
    required String payload,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       payload = Value(payload);
  static Insertable<EmbeddingProfile> custom({
    Expression<String>? id,
    Expression<String>? payload,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (payload != null) 'payload': payload,
      if (rowid != null) 'rowid': rowid,
    });
  }

  EmbeddingProfilesCompanion copyWith({
    Value<String>? id,
    Value<String>? payload,
    Value<int>? rowid,
  }) {
    return EmbeddingProfilesCompanion(
      id: id ?? this.id,
      payload: payload ?? this.payload,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('EmbeddingProfilesCompanion(')
          ..write('id: $id, ')
          ..write('payload: $payload, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class EmbeddingGenerations extends Table
    with TableInfo<EmbeddingGenerations, EmbeddingGeneration> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  EmbeddingGenerations(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL PRIMARY KEY',
  );
  static const VerificationMeta _profileIdMeta = const VerificationMeta(
    'profileId',
  );
  late final GeneratedColumn<String> profileId = GeneratedColumn<String>(
    'profile_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL REFERENCES embedding_profiles(id)',
  );
  static const VerificationMeta _frontierMeta = const VerificationMeta(
    'frontier',
  );
  late final GeneratedColumn<int> frontier = GeneratedColumn<int>(
    'frontier',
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
        'NOT NULL CHECK (state IN (\'staging\', \'active\', \'retired\', \'cancelled\'))',
  );
  @override
  List<GeneratedColumn> get $columns => [id, profileId, frontier, state];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'embedding_generations';
  @override
  VerificationContext validateIntegrity(
    Insertable<EmbeddingGeneration> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('profile_id')) {
      context.handle(
        _profileIdMeta,
        profileId.isAcceptableOrUnknown(data['profile_id']!, _profileIdMeta),
      );
    } else if (isInserting) {
      context.missing(_profileIdMeta);
    }
    if (data.containsKey('frontier')) {
      context.handle(
        _frontierMeta,
        frontier.isAcceptableOrUnknown(data['frontier']!, _frontierMeta),
      );
    } else if (isInserting) {
      context.missing(_frontierMeta);
    }
    if (data.containsKey('state')) {
      context.handle(
        _stateMeta,
        state.isAcceptableOrUnknown(data['state']!, _stateMeta),
      );
    } else if (isInserting) {
      context.missing(_stateMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  EmbeddingGeneration map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return EmbeddingGeneration(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      profileId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}profile_id'],
      )!,
      frontier: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}frontier'],
      )!,
      state: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}state'],
      )!,
    );
  }

  @override
  EmbeddingGenerations createAlias(String alias) {
    return EmbeddingGenerations(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
}

class EmbeddingGeneration extends DataClass
    implements Insertable<EmbeddingGeneration> {
  final String id;
  final String profileId;
  final int frontier;
  final String state;
  const EmbeddingGeneration({
    required this.id,
    required this.profileId,
    required this.frontier,
    required this.state,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['profile_id'] = Variable<String>(profileId);
    map['frontier'] = Variable<int>(frontier);
    map['state'] = Variable<String>(state);
    return map;
  }

  EmbeddingGenerationsCompanion toCompanion(bool nullToAbsent) {
    return EmbeddingGenerationsCompanion(
      id: Value(id),
      profileId: Value(profileId),
      frontier: Value(frontier),
      state: Value(state),
    );
  }

  factory EmbeddingGeneration.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return EmbeddingGeneration(
      id: serializer.fromJson<String>(json['id']),
      profileId: serializer.fromJson<String>(json['profile_id']),
      frontier: serializer.fromJson<int>(json['frontier']),
      state: serializer.fromJson<String>(json['state']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'profile_id': serializer.toJson<String>(profileId),
      'frontier': serializer.toJson<int>(frontier),
      'state': serializer.toJson<String>(state),
    };
  }

  EmbeddingGeneration copyWith({
    String? id,
    String? profileId,
    int? frontier,
    String? state,
  }) => EmbeddingGeneration(
    id: id ?? this.id,
    profileId: profileId ?? this.profileId,
    frontier: frontier ?? this.frontier,
    state: state ?? this.state,
  );
  EmbeddingGeneration copyWithCompanion(EmbeddingGenerationsCompanion data) {
    return EmbeddingGeneration(
      id: data.id.present ? data.id.value : this.id,
      profileId: data.profileId.present ? data.profileId.value : this.profileId,
      frontier: data.frontier.present ? data.frontier.value : this.frontier,
      state: data.state.present ? data.state.value : this.state,
    );
  }

  @override
  String toString() {
    return (StringBuffer('EmbeddingGeneration(')
          ..write('id: $id, ')
          ..write('profileId: $profileId, ')
          ..write('frontier: $frontier, ')
          ..write('state: $state')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, profileId, frontier, state);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EmbeddingGeneration &&
          other.id == this.id &&
          other.profileId == this.profileId &&
          other.frontier == this.frontier &&
          other.state == this.state);
}

class EmbeddingGenerationsCompanion
    extends UpdateCompanion<EmbeddingGeneration> {
  final Value<String> id;
  final Value<String> profileId;
  final Value<int> frontier;
  final Value<String> state;
  final Value<int> rowid;
  const EmbeddingGenerationsCompanion({
    this.id = const Value.absent(),
    this.profileId = const Value.absent(),
    this.frontier = const Value.absent(),
    this.state = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  EmbeddingGenerationsCompanion.insert({
    required String id,
    required String profileId,
    required int frontier,
    required String state,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       profileId = Value(profileId),
       frontier = Value(frontier),
       state = Value(state);
  static Insertable<EmbeddingGeneration> custom({
    Expression<String>? id,
    Expression<String>? profileId,
    Expression<int>? frontier,
    Expression<String>? state,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (profileId != null) 'profile_id': profileId,
      if (frontier != null) 'frontier': frontier,
      if (state != null) 'state': state,
      if (rowid != null) 'rowid': rowid,
    });
  }

  EmbeddingGenerationsCompanion copyWith({
    Value<String>? id,
    Value<String>? profileId,
    Value<int>? frontier,
    Value<String>? state,
    Value<int>? rowid,
  }) {
    return EmbeddingGenerationsCompanion(
      id: id ?? this.id,
      profileId: profileId ?? this.profileId,
      frontier: frontier ?? this.frontier,
      state: state ?? this.state,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (profileId.present) {
      map['profile_id'] = Variable<String>(profileId.value);
    }
    if (frontier.present) {
      map['frontier'] = Variable<int>(frontier.value);
    }
    if (state.present) {
      map['state'] = Variable<String>(state.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('EmbeddingGenerationsCompanion(')
          ..write('id: $id, ')
          ..write('profileId: $profileId, ')
          ..write('frontier: $frontier, ')
          ..write('state: $state, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class EmbeddingVectors extends Table
    with TableInfo<EmbeddingVectors, EmbeddingVector> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  EmbeddingVectors(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _generationIdMeta = const VerificationMeta(
    'generationId',
  );
  late final GeneratedColumn<String> generationId = GeneratedColumn<String>(
    'generation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL REFERENCES embedding_generations(id)',
  );
  static const VerificationMeta _sourceIdMeta = const VerificationMeta(
    'sourceId',
  );
  late final GeneratedColumn<String> sourceId = GeneratedColumn<String>(
    'source_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL REFERENCES source_heads(id)',
  );
  static const VerificationMeta _sourceRevisionMeta = const VerificationMeta(
    'sourceRevision',
  );
  late final GeneratedColumn<int> sourceRevision = GeneratedColumn<int>(
    'source_revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _inputHashMeta = const VerificationMeta(
    'inputHash',
  );
  late final GeneratedColumn<String> inputHash = GeneratedColumn<String>(
    'input_hash',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _vectorMeta = const VerificationMeta('vector');
  late final GeneratedColumn<String> vector = GeneratedColumn<String>(
    'vector',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [
    generationId,
    sourceId,
    sourceRevision,
    inputHash,
    vector,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'embedding_vectors';
  @override
  VerificationContext validateIntegrity(
    Insertable<EmbeddingVector> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('generation_id')) {
      context.handle(
        _generationIdMeta,
        generationId.isAcceptableOrUnknown(
          data['generation_id']!,
          _generationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_generationIdMeta);
    }
    if (data.containsKey('source_id')) {
      context.handle(
        _sourceIdMeta,
        sourceId.isAcceptableOrUnknown(data['source_id']!, _sourceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceIdMeta);
    }
    if (data.containsKey('source_revision')) {
      context.handle(
        _sourceRevisionMeta,
        sourceRevision.isAcceptableOrUnknown(
          data['source_revision']!,
          _sourceRevisionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_sourceRevisionMeta);
    }
    if (data.containsKey('input_hash')) {
      context.handle(
        _inputHashMeta,
        inputHash.isAcceptableOrUnknown(data['input_hash']!, _inputHashMeta),
      );
    } else if (isInserting) {
      context.missing(_inputHashMeta);
    }
    if (data.containsKey('vector')) {
      context.handle(
        _vectorMeta,
        vector.isAcceptableOrUnknown(data['vector']!, _vectorMeta),
      );
    } else if (isInserting) {
      context.missing(_vectorMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {generationId, sourceId};
  @override
  EmbeddingVector map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return EmbeddingVector(
      generationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}generation_id'],
      )!,
      sourceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_id'],
      )!,
      sourceRevision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}source_revision'],
      )!,
      inputHash: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}input_hash'],
      )!,
      vector: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}vector'],
      )!,
    );
  }

  @override
  EmbeddingVectors createAlias(String alias) {
    return EmbeddingVectors(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY(generation_id, source_id)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class EmbeddingVector extends DataClass implements Insertable<EmbeddingVector> {
  final String generationId;
  final String sourceId;
  final int sourceRevision;
  final String inputHash;
  final String vector;
  const EmbeddingVector({
    required this.generationId,
    required this.sourceId,
    required this.sourceRevision,
    required this.inputHash,
    required this.vector,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['generation_id'] = Variable<String>(generationId);
    map['source_id'] = Variable<String>(sourceId);
    map['source_revision'] = Variable<int>(sourceRevision);
    map['input_hash'] = Variable<String>(inputHash);
    map['vector'] = Variable<String>(vector);
    return map;
  }

  EmbeddingVectorsCompanion toCompanion(bool nullToAbsent) {
    return EmbeddingVectorsCompanion(
      generationId: Value(generationId),
      sourceId: Value(sourceId),
      sourceRevision: Value(sourceRevision),
      inputHash: Value(inputHash),
      vector: Value(vector),
    );
  }

  factory EmbeddingVector.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return EmbeddingVector(
      generationId: serializer.fromJson<String>(json['generation_id']),
      sourceId: serializer.fromJson<String>(json['source_id']),
      sourceRevision: serializer.fromJson<int>(json['source_revision']),
      inputHash: serializer.fromJson<String>(json['input_hash']),
      vector: serializer.fromJson<String>(json['vector']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'generation_id': serializer.toJson<String>(generationId),
      'source_id': serializer.toJson<String>(sourceId),
      'source_revision': serializer.toJson<int>(sourceRevision),
      'input_hash': serializer.toJson<String>(inputHash),
      'vector': serializer.toJson<String>(vector),
    };
  }

  EmbeddingVector copyWith({
    String? generationId,
    String? sourceId,
    int? sourceRevision,
    String? inputHash,
    String? vector,
  }) => EmbeddingVector(
    generationId: generationId ?? this.generationId,
    sourceId: sourceId ?? this.sourceId,
    sourceRevision: sourceRevision ?? this.sourceRevision,
    inputHash: inputHash ?? this.inputHash,
    vector: vector ?? this.vector,
  );
  EmbeddingVector copyWithCompanion(EmbeddingVectorsCompanion data) {
    return EmbeddingVector(
      generationId: data.generationId.present
          ? data.generationId.value
          : this.generationId,
      sourceId: data.sourceId.present ? data.sourceId.value : this.sourceId,
      sourceRevision: data.sourceRevision.present
          ? data.sourceRevision.value
          : this.sourceRevision,
      inputHash: data.inputHash.present ? data.inputHash.value : this.inputHash,
      vector: data.vector.present ? data.vector.value : this.vector,
    );
  }

  @override
  String toString() {
    return (StringBuffer('EmbeddingVector(')
          ..write('generationId: $generationId, ')
          ..write('sourceId: $sourceId, ')
          ..write('sourceRevision: $sourceRevision, ')
          ..write('inputHash: $inputHash, ')
          ..write('vector: $vector')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(generationId, sourceId, sourceRevision, inputHash, vector);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EmbeddingVector &&
          other.generationId == this.generationId &&
          other.sourceId == this.sourceId &&
          other.sourceRevision == this.sourceRevision &&
          other.inputHash == this.inputHash &&
          other.vector == this.vector);
}

class EmbeddingVectorsCompanion extends UpdateCompanion<EmbeddingVector> {
  final Value<String> generationId;
  final Value<String> sourceId;
  final Value<int> sourceRevision;
  final Value<String> inputHash;
  final Value<String> vector;
  final Value<int> rowid;
  const EmbeddingVectorsCompanion({
    this.generationId = const Value.absent(),
    this.sourceId = const Value.absent(),
    this.sourceRevision = const Value.absent(),
    this.inputHash = const Value.absent(),
    this.vector = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  EmbeddingVectorsCompanion.insert({
    required String generationId,
    required String sourceId,
    required int sourceRevision,
    required String inputHash,
    required String vector,
    this.rowid = const Value.absent(),
  }) : generationId = Value(generationId),
       sourceId = Value(sourceId),
       sourceRevision = Value(sourceRevision),
       inputHash = Value(inputHash),
       vector = Value(vector);
  static Insertable<EmbeddingVector> custom({
    Expression<String>? generationId,
    Expression<String>? sourceId,
    Expression<int>? sourceRevision,
    Expression<String>? inputHash,
    Expression<String>? vector,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (generationId != null) 'generation_id': generationId,
      if (sourceId != null) 'source_id': sourceId,
      if (sourceRevision != null) 'source_revision': sourceRevision,
      if (inputHash != null) 'input_hash': inputHash,
      if (vector != null) 'vector': vector,
      if (rowid != null) 'rowid': rowid,
    });
  }

  EmbeddingVectorsCompanion copyWith({
    Value<String>? generationId,
    Value<String>? sourceId,
    Value<int>? sourceRevision,
    Value<String>? inputHash,
    Value<String>? vector,
    Value<int>? rowid,
  }) {
    return EmbeddingVectorsCompanion(
      generationId: generationId ?? this.generationId,
      sourceId: sourceId ?? this.sourceId,
      sourceRevision: sourceRevision ?? this.sourceRevision,
      inputHash: inputHash ?? this.inputHash,
      vector: vector ?? this.vector,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (generationId.present) {
      map['generation_id'] = Variable<String>(generationId.value);
    }
    if (sourceId.present) {
      map['source_id'] = Variable<String>(sourceId.value);
    }
    if (sourceRevision.present) {
      map['source_revision'] = Variable<int>(sourceRevision.value);
    }
    if (inputHash.present) {
      map['input_hash'] = Variable<String>(inputHash.value);
    }
    if (vector.present) {
      map['vector'] = Variable<String>(vector.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('EmbeddingVectorsCompanion(')
          ..write('generationId: $generationId, ')
          ..write('sourceId: $sourceId, ')
          ..write('sourceRevision: $sourceRevision, ')
          ..write('inputHash: $inputHash, ')
          ..write('vector: $vector, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class EmbeddingActive extends Table
    with TableInfo<EmbeddingActive, EmbeddingActiveData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  EmbeddingActive(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'NOT NULL PRIMARY KEY CHECK (id = 1)',
  );
  static const VerificationMeta _generationIdMeta = const VerificationMeta(
    'generationId',
  );
  late final GeneratedColumn<String> generationId = GeneratedColumn<String>(
    'generation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL REFERENCES embedding_generations(id)',
  );
  @override
  List<GeneratedColumn> get $columns => [id, generationId];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'embedding_active';
  @override
  VerificationContext validateIntegrity(
    Insertable<EmbeddingActiveData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('generation_id')) {
      context.handle(
        _generationIdMeta,
        generationId.isAcceptableOrUnknown(
          data['generation_id']!,
          _generationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_generationIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  EmbeddingActiveData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return EmbeddingActiveData(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      generationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}generation_id'],
      )!,
    );
  }

  @override
  EmbeddingActive createAlias(String alias) {
    return EmbeddingActive(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
}

class EmbeddingActiveData extends DataClass
    implements Insertable<EmbeddingActiveData> {
  final int id;
  final String generationId;
  const EmbeddingActiveData({required this.id, required this.generationId});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['generation_id'] = Variable<String>(generationId);
    return map;
  }

  EmbeddingActiveCompanion toCompanion(bool nullToAbsent) {
    return EmbeddingActiveCompanion(
      id: Value(id),
      generationId: Value(generationId),
    );
  }

  factory EmbeddingActiveData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return EmbeddingActiveData(
      id: serializer.fromJson<int>(json['id']),
      generationId: serializer.fromJson<String>(json['generation_id']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'generation_id': serializer.toJson<String>(generationId),
    };
  }

  EmbeddingActiveData copyWith({int? id, String? generationId}) =>
      EmbeddingActiveData(
        id: id ?? this.id,
        generationId: generationId ?? this.generationId,
      );
  EmbeddingActiveData copyWithCompanion(EmbeddingActiveCompanion data) {
    return EmbeddingActiveData(
      id: data.id.present ? data.id.value : this.id,
      generationId: data.generationId.present
          ? data.generationId.value
          : this.generationId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('EmbeddingActiveData(')
          ..write('id: $id, ')
          ..write('generationId: $generationId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, generationId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EmbeddingActiveData &&
          other.id == this.id &&
          other.generationId == this.generationId);
}

class EmbeddingActiveCompanion extends UpdateCompanion<EmbeddingActiveData> {
  final Value<int> id;
  final Value<String> generationId;
  const EmbeddingActiveCompanion({
    this.id = const Value.absent(),
    this.generationId = const Value.absent(),
  });
  EmbeddingActiveCompanion.insert({
    this.id = const Value.absent(),
    required String generationId,
  }) : generationId = Value(generationId);
  static Insertable<EmbeddingActiveData> custom({
    Expression<int>? id,
    Expression<String>? generationId,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (generationId != null) 'generation_id': generationId,
    });
  }

  EmbeddingActiveCompanion copyWith({
    Value<int>? id,
    Value<String>? generationId,
  }) {
    return EmbeddingActiveCompanion(
      id: id ?? this.id,
      generationId: generationId ?? this.generationId,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (generationId.present) {
      map['generation_id'] = Variable<String>(generationId.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('EmbeddingActiveCompanion(')
          ..write('id: $id, ')
          ..write('generationId: $generationId')
          ..write(')'))
        .toString();
  }
}

class SynthesisState extends Table
    with TableInfo<SynthesisState, SynthesisStateData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  SynthesisState(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _jobIdMeta = const VerificationMeta('jobId');
  late final GeneratedColumn<String> jobId = GeneratedColumn<String>(
    'job_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL PRIMARY KEY REFERENCES outbox_jobs(id)',
  );
  static const VerificationMeta _outcomeMeta = const VerificationMeta(
    'outcome',
  );
  late final GeneratedColumn<String> outcome = GeneratedColumn<String>(
    'outcome',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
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
  static const VerificationMeta _manifestMeta = const VerificationMeta(
    'manifest',
  );
  late final GeneratedColumn<String> manifest = GeneratedColumn<String>(
    'manifest',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _receiptMeta = const VerificationMeta(
    'receipt',
  );
  late final GeneratedColumn<String> receipt = GeneratedColumn<String>(
    'receipt',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  @override
  List<GeneratedColumn> get $columns => [
    jobId,
    outcome,
    reason,
    manifest,
    receipt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'synthesis_state';
  @override
  VerificationContext validateIntegrity(
    Insertable<SynthesisStateData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('job_id')) {
      context.handle(
        _jobIdMeta,
        jobId.isAcceptableOrUnknown(data['job_id']!, _jobIdMeta),
      );
    } else if (isInserting) {
      context.missing(_jobIdMeta);
    }
    if (data.containsKey('outcome')) {
      context.handle(
        _outcomeMeta,
        outcome.isAcceptableOrUnknown(data['outcome']!, _outcomeMeta),
      );
    } else if (isInserting) {
      context.missing(_outcomeMeta);
    }
    if (data.containsKey('reason')) {
      context.handle(
        _reasonMeta,
        reason.isAcceptableOrUnknown(data['reason']!, _reasonMeta),
      );
    }
    if (data.containsKey('manifest')) {
      context.handle(
        _manifestMeta,
        manifest.isAcceptableOrUnknown(data['manifest']!, _manifestMeta),
      );
    }
    if (data.containsKey('receipt')) {
      context.handle(
        _receiptMeta,
        receipt.isAcceptableOrUnknown(data['receipt']!, _receiptMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {jobId};
  @override
  SynthesisStateData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SynthesisStateData(
      jobId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}job_id'],
      )!,
      outcome: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}outcome'],
      )!,
      reason: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}reason'],
      ),
      manifest: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}manifest'],
      ),
      receipt: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}receipt'],
      ),
    );
  }

  @override
  SynthesisState createAlias(String alias) {
    return SynthesisState(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
}

class SynthesisStateData extends DataClass
    implements Insertable<SynthesisStateData> {
  final String jobId;
  final String outcome;
  final String? reason;
  final String? manifest;
  final String? receipt;
  const SynthesisStateData({
    required this.jobId,
    required this.outcome,
    this.reason,
    this.manifest,
    this.receipt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['job_id'] = Variable<String>(jobId);
    map['outcome'] = Variable<String>(outcome);
    if (!nullToAbsent || reason != null) {
      map['reason'] = Variable<String>(reason);
    }
    if (!nullToAbsent || manifest != null) {
      map['manifest'] = Variable<String>(manifest);
    }
    if (!nullToAbsent || receipt != null) {
      map['receipt'] = Variable<String>(receipt);
    }
    return map;
  }

  SynthesisStateCompanion toCompanion(bool nullToAbsent) {
    return SynthesisStateCompanion(
      jobId: Value(jobId),
      outcome: Value(outcome),
      reason: reason == null && nullToAbsent
          ? const Value.absent()
          : Value(reason),
      manifest: manifest == null && nullToAbsent
          ? const Value.absent()
          : Value(manifest),
      receipt: receipt == null && nullToAbsent
          ? const Value.absent()
          : Value(receipt),
    );
  }

  factory SynthesisStateData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SynthesisStateData(
      jobId: serializer.fromJson<String>(json['job_id']),
      outcome: serializer.fromJson<String>(json['outcome']),
      reason: serializer.fromJson<String?>(json['reason']),
      manifest: serializer.fromJson<String?>(json['manifest']),
      receipt: serializer.fromJson<String?>(json['receipt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'job_id': serializer.toJson<String>(jobId),
      'outcome': serializer.toJson<String>(outcome),
      'reason': serializer.toJson<String?>(reason),
      'manifest': serializer.toJson<String?>(manifest),
      'receipt': serializer.toJson<String?>(receipt),
    };
  }

  SynthesisStateData copyWith({
    String? jobId,
    String? outcome,
    Value<String?> reason = const Value.absent(),
    Value<String?> manifest = const Value.absent(),
    Value<String?> receipt = const Value.absent(),
  }) => SynthesisStateData(
    jobId: jobId ?? this.jobId,
    outcome: outcome ?? this.outcome,
    reason: reason.present ? reason.value : this.reason,
    manifest: manifest.present ? manifest.value : this.manifest,
    receipt: receipt.present ? receipt.value : this.receipt,
  );
  SynthesisStateData copyWithCompanion(SynthesisStateCompanion data) {
    return SynthesisStateData(
      jobId: data.jobId.present ? data.jobId.value : this.jobId,
      outcome: data.outcome.present ? data.outcome.value : this.outcome,
      reason: data.reason.present ? data.reason.value : this.reason,
      manifest: data.manifest.present ? data.manifest.value : this.manifest,
      receipt: data.receipt.present ? data.receipt.value : this.receipt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SynthesisStateData(')
          ..write('jobId: $jobId, ')
          ..write('outcome: $outcome, ')
          ..write('reason: $reason, ')
          ..write('manifest: $manifest, ')
          ..write('receipt: $receipt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(jobId, outcome, reason, manifest, receipt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SynthesisStateData &&
          other.jobId == this.jobId &&
          other.outcome == this.outcome &&
          other.reason == this.reason &&
          other.manifest == this.manifest &&
          other.receipt == this.receipt);
}

class SynthesisStateCompanion extends UpdateCompanion<SynthesisStateData> {
  final Value<String> jobId;
  final Value<String> outcome;
  final Value<String?> reason;
  final Value<String?> manifest;
  final Value<String?> receipt;
  final Value<int> rowid;
  const SynthesisStateCompanion({
    this.jobId = const Value.absent(),
    this.outcome = const Value.absent(),
    this.reason = const Value.absent(),
    this.manifest = const Value.absent(),
    this.receipt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SynthesisStateCompanion.insert({
    required String jobId,
    required String outcome,
    this.reason = const Value.absent(),
    this.manifest = const Value.absent(),
    this.receipt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : jobId = Value(jobId),
       outcome = Value(outcome);
  static Insertable<SynthesisStateData> custom({
    Expression<String>? jobId,
    Expression<String>? outcome,
    Expression<String>? reason,
    Expression<String>? manifest,
    Expression<String>? receipt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (jobId != null) 'job_id': jobId,
      if (outcome != null) 'outcome': outcome,
      if (reason != null) 'reason': reason,
      if (manifest != null) 'manifest': manifest,
      if (receipt != null) 'receipt': receipt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SynthesisStateCompanion copyWith({
    Value<String>? jobId,
    Value<String>? outcome,
    Value<String?>? reason,
    Value<String?>? manifest,
    Value<String?>? receipt,
    Value<int>? rowid,
  }) {
    return SynthesisStateCompanion(
      jobId: jobId ?? this.jobId,
      outcome: outcome ?? this.outcome,
      reason: reason ?? this.reason,
      manifest: manifest ?? this.manifest,
      receipt: receipt ?? this.receipt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (jobId.present) {
      map['job_id'] = Variable<String>(jobId.value);
    }
    if (outcome.present) {
      map['outcome'] = Variable<String>(outcome.value);
    }
    if (reason.present) {
      map['reason'] = Variable<String>(reason.value);
    }
    if (manifest.present) {
      map['manifest'] = Variable<String>(manifest.value);
    }
    if (receipt.present) {
      map['receipt'] = Variable<String>(receipt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SynthesisStateCompanion(')
          ..write('jobId: $jobId, ')
          ..write('outcome: $outcome, ')
          ..write('reason: $reason, ')
          ..write('manifest: $manifest, ')
          ..write('receipt: $receipt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class SynthesisProgress extends Table
    with TableInfo<SynthesisProgress, SynthesisProgressData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  SynthesisProgress(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _jobIdMeta = const VerificationMeta('jobId');
  late final GeneratedColumn<String> jobId = GeneratedColumn<String>(
    'job_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL PRIMARY KEY REFERENCES outbox_jobs(id)',
  );
  static const VerificationMeta _meetingIdMeta = const VerificationMeta(
    'meetingId',
  );
  late final GeneratedColumn<String> meetingId = GeneratedColumn<String>(
    'meeting_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL UNIQUE',
  );
  static const VerificationMeta _planKeyMeta = const VerificationMeta(
    'planKey',
  );
  late final GeneratedColumn<String> planKey = GeneratedColumn<String>(
    'plan_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _windowsMeta = const VerificationMeta(
    'windows',
  );
  late final GeneratedColumn<String> windows = GeneratedColumn<String>(
    'windows',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _resultsMeta = const VerificationMeta(
    'results',
  );
  late final GeneratedColumn<String> results = GeneratedColumn<String>(
    'results',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _stageAttemptsMeta = const VerificationMeta(
    'stageAttempts',
  );
  late final GeneratedColumn<int> stageAttempts = GeneratedColumn<int>(
    'stage_attempts',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'NOT NULL DEFAULT 0',
    defaultValue: const CustomExpression('0'),
  );
  static const VerificationMeta _proposalMeta = const VerificationMeta(
    'proposal',
  );
  late final GeneratedColumn<String> proposal = GeneratedColumn<String>(
    'proposal',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  @override
  List<GeneratedColumn> get $columns => [
    jobId,
    meetingId,
    planKey,
    windows,
    results,
    stageAttempts,
    proposal,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'synthesis_progress';
  @override
  VerificationContext validateIntegrity(
    Insertable<SynthesisProgressData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('job_id')) {
      context.handle(
        _jobIdMeta,
        jobId.isAcceptableOrUnknown(data['job_id']!, _jobIdMeta),
      );
    } else if (isInserting) {
      context.missing(_jobIdMeta);
    }
    if (data.containsKey('meeting_id')) {
      context.handle(
        _meetingIdMeta,
        meetingId.isAcceptableOrUnknown(data['meeting_id']!, _meetingIdMeta),
      );
    } else if (isInserting) {
      context.missing(_meetingIdMeta);
    }
    if (data.containsKey('plan_key')) {
      context.handle(
        _planKeyMeta,
        planKey.isAcceptableOrUnknown(data['plan_key']!, _planKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_planKeyMeta);
    }
    if (data.containsKey('windows')) {
      context.handle(
        _windowsMeta,
        windows.isAcceptableOrUnknown(data['windows']!, _windowsMeta),
      );
    } else if (isInserting) {
      context.missing(_windowsMeta);
    }
    if (data.containsKey('results')) {
      context.handle(
        _resultsMeta,
        results.isAcceptableOrUnknown(data['results']!, _resultsMeta),
      );
    } else if (isInserting) {
      context.missing(_resultsMeta);
    }
    if (data.containsKey('stage_attempts')) {
      context.handle(
        _stageAttemptsMeta,
        stageAttempts.isAcceptableOrUnknown(
          data['stage_attempts']!,
          _stageAttemptsMeta,
        ),
      );
    }
    if (data.containsKey('proposal')) {
      context.handle(
        _proposalMeta,
        proposal.isAcceptableOrUnknown(data['proposal']!, _proposalMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {jobId};
  @override
  SynthesisProgressData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SynthesisProgressData(
      jobId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}job_id'],
      )!,
      meetingId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}meeting_id'],
      )!,
      planKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}plan_key'],
      )!,
      windows: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}windows'],
      )!,
      results: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}results'],
      )!,
      stageAttempts: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}stage_attempts'],
      )!,
      proposal: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}proposal'],
      ),
    );
  }

  @override
  SynthesisProgress createAlias(String alias) {
    return SynthesisProgress(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
}

class SynthesisProgressData extends DataClass
    implements Insertable<SynthesisProgressData> {
  final String jobId;
  final String meetingId;
  final String planKey;
  final String windows;
  final String results;
  final int stageAttempts;
  final String? proposal;
  const SynthesisProgressData({
    required this.jobId,
    required this.meetingId,
    required this.planKey,
    required this.windows,
    required this.results,
    required this.stageAttempts,
    this.proposal,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['job_id'] = Variable<String>(jobId);
    map['meeting_id'] = Variable<String>(meetingId);
    map['plan_key'] = Variable<String>(planKey);
    map['windows'] = Variable<String>(windows);
    map['results'] = Variable<String>(results);
    map['stage_attempts'] = Variable<int>(stageAttempts);
    if (!nullToAbsent || proposal != null) {
      map['proposal'] = Variable<String>(proposal);
    }
    return map;
  }

  SynthesisProgressCompanion toCompanion(bool nullToAbsent) {
    return SynthesisProgressCompanion(
      jobId: Value(jobId),
      meetingId: Value(meetingId),
      planKey: Value(planKey),
      windows: Value(windows),
      results: Value(results),
      stageAttempts: Value(stageAttempts),
      proposal: proposal == null && nullToAbsent
          ? const Value.absent()
          : Value(proposal),
    );
  }

  factory SynthesisProgressData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SynthesisProgressData(
      jobId: serializer.fromJson<String>(json['job_id']),
      meetingId: serializer.fromJson<String>(json['meeting_id']),
      planKey: serializer.fromJson<String>(json['plan_key']),
      windows: serializer.fromJson<String>(json['windows']),
      results: serializer.fromJson<String>(json['results']),
      stageAttempts: serializer.fromJson<int>(json['stage_attempts']),
      proposal: serializer.fromJson<String?>(json['proposal']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'job_id': serializer.toJson<String>(jobId),
      'meeting_id': serializer.toJson<String>(meetingId),
      'plan_key': serializer.toJson<String>(planKey),
      'windows': serializer.toJson<String>(windows),
      'results': serializer.toJson<String>(results),
      'stage_attempts': serializer.toJson<int>(stageAttempts),
      'proposal': serializer.toJson<String?>(proposal),
    };
  }

  SynthesisProgressData copyWith({
    String? jobId,
    String? meetingId,
    String? planKey,
    String? windows,
    String? results,
    int? stageAttempts,
    Value<String?> proposal = const Value.absent(),
  }) => SynthesisProgressData(
    jobId: jobId ?? this.jobId,
    meetingId: meetingId ?? this.meetingId,
    planKey: planKey ?? this.planKey,
    windows: windows ?? this.windows,
    results: results ?? this.results,
    stageAttempts: stageAttempts ?? this.stageAttempts,
    proposal: proposal.present ? proposal.value : this.proposal,
  );
  SynthesisProgressData copyWithCompanion(SynthesisProgressCompanion data) {
    return SynthesisProgressData(
      jobId: data.jobId.present ? data.jobId.value : this.jobId,
      meetingId: data.meetingId.present ? data.meetingId.value : this.meetingId,
      planKey: data.planKey.present ? data.planKey.value : this.planKey,
      windows: data.windows.present ? data.windows.value : this.windows,
      results: data.results.present ? data.results.value : this.results,
      stageAttempts: data.stageAttempts.present
          ? data.stageAttempts.value
          : this.stageAttempts,
      proposal: data.proposal.present ? data.proposal.value : this.proposal,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SynthesisProgressData(')
          ..write('jobId: $jobId, ')
          ..write('meetingId: $meetingId, ')
          ..write('planKey: $planKey, ')
          ..write('windows: $windows, ')
          ..write('results: $results, ')
          ..write('stageAttempts: $stageAttempts, ')
          ..write('proposal: $proposal')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    jobId,
    meetingId,
    planKey,
    windows,
    results,
    stageAttempts,
    proposal,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SynthesisProgressData &&
          other.jobId == this.jobId &&
          other.meetingId == this.meetingId &&
          other.planKey == this.planKey &&
          other.windows == this.windows &&
          other.results == this.results &&
          other.stageAttempts == this.stageAttempts &&
          other.proposal == this.proposal);
}

class SynthesisProgressCompanion
    extends UpdateCompanion<SynthesisProgressData> {
  final Value<String> jobId;
  final Value<String> meetingId;
  final Value<String> planKey;
  final Value<String> windows;
  final Value<String> results;
  final Value<int> stageAttempts;
  final Value<String?> proposal;
  final Value<int> rowid;
  const SynthesisProgressCompanion({
    this.jobId = const Value.absent(),
    this.meetingId = const Value.absent(),
    this.planKey = const Value.absent(),
    this.windows = const Value.absent(),
    this.results = const Value.absent(),
    this.stageAttempts = const Value.absent(),
    this.proposal = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SynthesisProgressCompanion.insert({
    required String jobId,
    required String meetingId,
    required String planKey,
    required String windows,
    required String results,
    this.stageAttempts = const Value.absent(),
    this.proposal = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : jobId = Value(jobId),
       meetingId = Value(meetingId),
       planKey = Value(planKey),
       windows = Value(windows),
       results = Value(results);
  static Insertable<SynthesisProgressData> custom({
    Expression<String>? jobId,
    Expression<String>? meetingId,
    Expression<String>? planKey,
    Expression<String>? windows,
    Expression<String>? results,
    Expression<int>? stageAttempts,
    Expression<String>? proposal,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (jobId != null) 'job_id': jobId,
      if (meetingId != null) 'meeting_id': meetingId,
      if (planKey != null) 'plan_key': planKey,
      if (windows != null) 'windows': windows,
      if (results != null) 'results': results,
      if (stageAttempts != null) 'stage_attempts': stageAttempts,
      if (proposal != null) 'proposal': proposal,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SynthesisProgressCompanion copyWith({
    Value<String>? jobId,
    Value<String>? meetingId,
    Value<String>? planKey,
    Value<String>? windows,
    Value<String>? results,
    Value<int>? stageAttempts,
    Value<String?>? proposal,
    Value<int>? rowid,
  }) {
    return SynthesisProgressCompanion(
      jobId: jobId ?? this.jobId,
      meetingId: meetingId ?? this.meetingId,
      planKey: planKey ?? this.planKey,
      windows: windows ?? this.windows,
      results: results ?? this.results,
      stageAttempts: stageAttempts ?? this.stageAttempts,
      proposal: proposal ?? this.proposal,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (jobId.present) {
      map['job_id'] = Variable<String>(jobId.value);
    }
    if (meetingId.present) {
      map['meeting_id'] = Variable<String>(meetingId.value);
    }
    if (planKey.present) {
      map['plan_key'] = Variable<String>(planKey.value);
    }
    if (windows.present) {
      map['windows'] = Variable<String>(windows.value);
    }
    if (results.present) {
      map['results'] = Variable<String>(results.value);
    }
    if (stageAttempts.present) {
      map['stage_attempts'] = Variable<int>(stageAttempts.value);
    }
    if (proposal.present) {
      map['proposal'] = Variable<String>(proposal.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SynthesisProgressCompanion(')
          ..write('jobId: $jobId, ')
          ..write('meetingId: $meetingId, ')
          ..write('planKey: $planKey, ')
          ..write('windows: $windows, ')
          ..write('results: $results, ')
          ..write('stageAttempts: $stageAttempts, ')
          ..write('proposal: $proposal, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class SynthesisStageAdmissions extends Table
    with TableInfo<SynthesisStageAdmissions, SynthesisStageAdmission> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  SynthesisStageAdmissions(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _frontierKeyMeta = const VerificationMeta(
    'frontierKey',
  );
  late final GeneratedColumn<String> frontierKey = GeneratedColumn<String>(
    'frontier_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _stageMeta = const VerificationMeta('stage');
  late final GeneratedColumn<int> stage = GeneratedColumn<int>(
    'stage',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [frontierKey, stage];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'synthesis_stage_admissions';
  @override
  VerificationContext validateIntegrity(
    Insertable<SynthesisStageAdmission> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('frontier_key')) {
      context.handle(
        _frontierKeyMeta,
        frontierKey.isAcceptableOrUnknown(
          data['frontier_key']!,
          _frontierKeyMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_frontierKeyMeta);
    }
    if (data.containsKey('stage')) {
      context.handle(
        _stageMeta,
        stage.isAcceptableOrUnknown(data['stage']!, _stageMeta),
      );
    } else if (isInserting) {
      context.missing(_stageMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {frontierKey, stage};
  @override
  SynthesisStageAdmission map(
    Map<String, dynamic> data, {
    String? tablePrefix,
  }) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SynthesisStageAdmission(
      frontierKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}frontier_key'],
      )!,
      stage: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}stage'],
      )!,
    );
  }

  @override
  SynthesisStageAdmissions createAlias(String alias) {
    return SynthesisStageAdmissions(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY(frontier_key, stage)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class SynthesisStageAdmission extends DataClass
    implements Insertable<SynthesisStageAdmission> {
  final String frontierKey;
  final int stage;
  const SynthesisStageAdmission({
    required this.frontierKey,
    required this.stage,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['frontier_key'] = Variable<String>(frontierKey);
    map['stage'] = Variable<int>(stage);
    return map;
  }

  SynthesisStageAdmissionsCompanion toCompanion(bool nullToAbsent) {
    return SynthesisStageAdmissionsCompanion(
      frontierKey: Value(frontierKey),
      stage: Value(stage),
    );
  }

  factory SynthesisStageAdmission.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SynthesisStageAdmission(
      frontierKey: serializer.fromJson<String>(json['frontier_key']),
      stage: serializer.fromJson<int>(json['stage']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'frontier_key': serializer.toJson<String>(frontierKey),
      'stage': serializer.toJson<int>(stage),
    };
  }

  SynthesisStageAdmission copyWith({String? frontierKey, int? stage}) =>
      SynthesisStageAdmission(
        frontierKey: frontierKey ?? this.frontierKey,
        stage: stage ?? this.stage,
      );
  SynthesisStageAdmission copyWithCompanion(
    SynthesisStageAdmissionsCompanion data,
  ) {
    return SynthesisStageAdmission(
      frontierKey: data.frontierKey.present
          ? data.frontierKey.value
          : this.frontierKey,
      stage: data.stage.present ? data.stage.value : this.stage,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SynthesisStageAdmission(')
          ..write('frontierKey: $frontierKey, ')
          ..write('stage: $stage')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(frontierKey, stage);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SynthesisStageAdmission &&
          other.frontierKey == this.frontierKey &&
          other.stage == this.stage);
}

class SynthesisStageAdmissionsCompanion
    extends UpdateCompanion<SynthesisStageAdmission> {
  final Value<String> frontierKey;
  final Value<int> stage;
  final Value<int> rowid;
  const SynthesisStageAdmissionsCompanion({
    this.frontierKey = const Value.absent(),
    this.stage = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SynthesisStageAdmissionsCompanion.insert({
    required String frontierKey,
    required int stage,
    this.rowid = const Value.absent(),
  }) : frontierKey = Value(frontierKey),
       stage = Value(stage);
  static Insertable<SynthesisStageAdmission> custom({
    Expression<String>? frontierKey,
    Expression<int>? stage,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (frontierKey != null) 'frontier_key': frontierKey,
      if (stage != null) 'stage': stage,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SynthesisStageAdmissionsCompanion copyWith({
    Value<String>? frontierKey,
    Value<int>? stage,
    Value<int>? rowid,
  }) {
    return SynthesisStageAdmissionsCompanion(
      frontierKey: frontierKey ?? this.frontierKey,
      stage: stage ?? this.stage,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (frontierKey.present) {
      map['frontier_key'] = Variable<String>(frontierKey.value);
    }
    if (stage.present) {
      map['stage'] = Variable<int>(stage.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SynthesisStageAdmissionsCompanion(')
          ..write('frontierKey: $frontierKey, ')
          ..write('stage: $stage, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class ArchiveIdentity extends Table
    with TableInfo<ArchiveIdentity, ArchiveIdentityData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  ArchiveIdentity(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'NOT NULL PRIMARY KEY CHECK (id = 1)',
  );
  static const VerificationMeta _identityMeta = const VerificationMeta(
    'identity',
  );
  late final GeneratedColumn<String> identity = GeneratedColumn<String>(
    'identity',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [id, identity];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'archive_identity';
  @override
  VerificationContext validateIntegrity(
    Insertable<ArchiveIdentityData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('identity')) {
      context.handle(
        _identityMeta,
        identity.isAcceptableOrUnknown(data['identity']!, _identityMeta),
      );
    } else if (isInserting) {
      context.missing(_identityMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ArchiveIdentityData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ArchiveIdentityData(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      identity: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}identity'],
      )!,
    );
  }

  @override
  ArchiveIdentity createAlias(String alias) {
    return ArchiveIdentity(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
}

class ArchiveIdentityData extends DataClass
    implements Insertable<ArchiveIdentityData> {
  final int id;
  final String identity;
  const ArchiveIdentityData({required this.id, required this.identity});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['identity'] = Variable<String>(identity);
    return map;
  }

  ArchiveIdentityCompanion toCompanion(bool nullToAbsent) {
    return ArchiveIdentityCompanion(id: Value(id), identity: Value(identity));
  }

  factory ArchiveIdentityData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ArchiveIdentityData(
      id: serializer.fromJson<int>(json['id']),
      identity: serializer.fromJson<String>(json['identity']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'identity': serializer.toJson<String>(identity),
    };
  }

  ArchiveIdentityData copyWith({int? id, String? identity}) =>
      ArchiveIdentityData(
        id: id ?? this.id,
        identity: identity ?? this.identity,
      );
  ArchiveIdentityData copyWithCompanion(ArchiveIdentityCompanion data) {
    return ArchiveIdentityData(
      id: data.id.present ? data.id.value : this.id,
      identity: data.identity.present ? data.identity.value : this.identity,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ArchiveIdentityData(')
          ..write('id: $id, ')
          ..write('identity: $identity')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, identity);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ArchiveIdentityData &&
          other.id == this.id &&
          other.identity == this.identity);
}

class ArchiveIdentityCompanion extends UpdateCompanion<ArchiveIdentityData> {
  final Value<int> id;
  final Value<String> identity;
  const ArchiveIdentityCompanion({
    this.id = const Value.absent(),
    this.identity = const Value.absent(),
  });
  ArchiveIdentityCompanion.insert({
    this.id = const Value.absent(),
    required String identity,
  }) : identity = Value(identity);
  static Insertable<ArchiveIdentityData> custom({
    Expression<int>? id,
    Expression<String>? identity,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (identity != null) 'identity': identity,
    });
  }

  ArchiveIdentityCompanion copyWith({Value<int>? id, Value<String>? identity}) {
    return ArchiveIdentityCompanion(
      id: id ?? this.id,
      identity: identity ?? this.identity,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (identity.present) {
      map['identity'] = Variable<String>(identity.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ArchiveIdentityCompanion(')
          ..write('id: $id, ')
          ..write('identity: $identity')
          ..write(')'))
        .toString();
  }
}

class MeetingSpeakerNames extends Table
    with TableInfo<MeetingSpeakerNames, MeetingSpeakerNameRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  MeetingSpeakerNames(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _meetingIdMeta = const VerificationMeta(
    'meetingId',
  );
  late final GeneratedColumn<String> meetingId = GeneratedColumn<String>(
    'meeting_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints:
        'NOT NULL REFERENCES meeting_records(id)ON DELETE CASCADE',
  );
  static const VerificationMeta _trackMeta = const VerificationMeta('track');
  late final GeneratedColumn<String> track = GeneratedColumn<String>(
    'track',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _speakerKeyMeta = const VerificationMeta(
    'speakerKey',
  );
  late final GeneratedColumn<String> speakerKey = GeneratedColumn<String>(
    'speaker_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _displayNameMeta = const VerificationMeta(
    'displayName',
  );
  late final GeneratedColumn<String> displayName = GeneratedColumn<String>(
    'display_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _revisionMeta = const VerificationMeta(
    'revision',
  );
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
    'revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (revision > 0)',
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [
    meetingId,
    track,
    speakerKey,
    displayName,
    revision,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'meeting_speaker_names';
  @override
  VerificationContext validateIntegrity(
    Insertable<MeetingSpeakerNameRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('meeting_id')) {
      context.handle(
        _meetingIdMeta,
        meetingId.isAcceptableOrUnknown(data['meeting_id']!, _meetingIdMeta),
      );
    } else if (isInserting) {
      context.missing(_meetingIdMeta);
    }
    if (data.containsKey('track')) {
      context.handle(
        _trackMeta,
        track.isAcceptableOrUnknown(data['track']!, _trackMeta),
      );
    } else if (isInserting) {
      context.missing(_trackMeta);
    }
    if (data.containsKey('speaker_key')) {
      context.handle(
        _speakerKeyMeta,
        speakerKey.isAcceptableOrUnknown(data['speaker_key']!, _speakerKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_speakerKeyMeta);
    }
    if (data.containsKey('display_name')) {
      context.handle(
        _displayNameMeta,
        displayName.isAcceptableOrUnknown(
          data['display_name']!,
          _displayNameMeta,
        ),
      );
    }
    if (data.containsKey('revision')) {
      context.handle(
        _revisionMeta,
        revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta),
      );
    } else if (isInserting) {
      context.missing(_revisionMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {meetingId, track, speakerKey};
  @override
  MeetingSpeakerNameRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return MeetingSpeakerNameRow(
      meetingId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}meeting_id'],
      )!,
      track: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}track'],
      )!,
      speakerKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}speaker_key'],
      )!,
      displayName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}display_name'],
      ),
      revision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}revision'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  MeetingSpeakerNames createAlias(String alias) {
    return MeetingSpeakerNames(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY(meeting_id, track, speaker_key)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class MeetingSpeakerNameRow extends DataClass
    implements Insertable<MeetingSpeakerNameRow> {
  final String meetingId;
  final String track;
  final String speakerKey;
  final String? displayName;
  final int revision;
  final int createdAt;
  final int updatedAt;
  const MeetingSpeakerNameRow({
    required this.meetingId,
    required this.track,
    required this.speakerKey,
    this.displayName,
    required this.revision,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['meeting_id'] = Variable<String>(meetingId);
    map['track'] = Variable<String>(track);
    map['speaker_key'] = Variable<String>(speakerKey);
    if (!nullToAbsent || displayName != null) {
      map['display_name'] = Variable<String>(displayName);
    }
    map['revision'] = Variable<int>(revision);
    map['created_at'] = Variable<int>(createdAt);
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  MeetingSpeakerNamesCompanion toCompanion(bool nullToAbsent) {
    return MeetingSpeakerNamesCompanion(
      meetingId: Value(meetingId),
      track: Value(track),
      speakerKey: Value(speakerKey),
      displayName: displayName == null && nullToAbsent
          ? const Value.absent()
          : Value(displayName),
      revision: Value(revision),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory MeetingSpeakerNameRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return MeetingSpeakerNameRow(
      meetingId: serializer.fromJson<String>(json['meeting_id']),
      track: serializer.fromJson<String>(json['track']),
      speakerKey: serializer.fromJson<String>(json['speaker_key']),
      displayName: serializer.fromJson<String?>(json['display_name']),
      revision: serializer.fromJson<int>(json['revision']),
      createdAt: serializer.fromJson<int>(json['created_at']),
      updatedAt: serializer.fromJson<int>(json['updated_at']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'meeting_id': serializer.toJson<String>(meetingId),
      'track': serializer.toJson<String>(track),
      'speaker_key': serializer.toJson<String>(speakerKey),
      'display_name': serializer.toJson<String?>(displayName),
      'revision': serializer.toJson<int>(revision),
      'created_at': serializer.toJson<int>(createdAt),
      'updated_at': serializer.toJson<int>(updatedAt),
    };
  }

  MeetingSpeakerNameRow copyWith({
    String? meetingId,
    String? track,
    String? speakerKey,
    Value<String?> displayName = const Value.absent(),
    int? revision,
    int? createdAt,
    int? updatedAt,
  }) => MeetingSpeakerNameRow(
    meetingId: meetingId ?? this.meetingId,
    track: track ?? this.track,
    speakerKey: speakerKey ?? this.speakerKey,
    displayName: displayName.present ? displayName.value : this.displayName,
    revision: revision ?? this.revision,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  MeetingSpeakerNameRow copyWithCompanion(MeetingSpeakerNamesCompanion data) {
    return MeetingSpeakerNameRow(
      meetingId: data.meetingId.present ? data.meetingId.value : this.meetingId,
      track: data.track.present ? data.track.value : this.track,
      speakerKey: data.speakerKey.present
          ? data.speakerKey.value
          : this.speakerKey,
      displayName: data.displayName.present
          ? data.displayName.value
          : this.displayName,
      revision: data.revision.present ? data.revision.value : this.revision,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('MeetingSpeakerNameRow(')
          ..write('meetingId: $meetingId, ')
          ..write('track: $track, ')
          ..write('speakerKey: $speakerKey, ')
          ..write('displayName: $displayName, ')
          ..write('revision: $revision, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    meetingId,
    track,
    speakerKey,
    displayName,
    revision,
    createdAt,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MeetingSpeakerNameRow &&
          other.meetingId == this.meetingId &&
          other.track == this.track &&
          other.speakerKey == this.speakerKey &&
          other.displayName == this.displayName &&
          other.revision == this.revision &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class MeetingSpeakerNamesCompanion
    extends UpdateCompanion<MeetingSpeakerNameRow> {
  final Value<String> meetingId;
  final Value<String> track;
  final Value<String> speakerKey;
  final Value<String?> displayName;
  final Value<int> revision;
  final Value<int> createdAt;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const MeetingSpeakerNamesCompanion({
    this.meetingId = const Value.absent(),
    this.track = const Value.absent(),
    this.speakerKey = const Value.absent(),
    this.displayName = const Value.absent(),
    this.revision = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  MeetingSpeakerNamesCompanion.insert({
    required String meetingId,
    required String track,
    required String speakerKey,
    this.displayName = const Value.absent(),
    required int revision,
    required int createdAt,
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : meetingId = Value(meetingId),
       track = Value(track),
       speakerKey = Value(speakerKey),
       revision = Value(revision),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<MeetingSpeakerNameRow> custom({
    Expression<String>? meetingId,
    Expression<String>? track,
    Expression<String>? speakerKey,
    Expression<String>? displayName,
    Expression<int>? revision,
    Expression<int>? createdAt,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (meetingId != null) 'meeting_id': meetingId,
      if (track != null) 'track': track,
      if (speakerKey != null) 'speaker_key': speakerKey,
      if (displayName != null) 'display_name': displayName,
      if (revision != null) 'revision': revision,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  MeetingSpeakerNamesCompanion copyWith({
    Value<String>? meetingId,
    Value<String>? track,
    Value<String>? speakerKey,
    Value<String?>? displayName,
    Value<int>? revision,
    Value<int>? createdAt,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return MeetingSpeakerNamesCompanion(
      meetingId: meetingId ?? this.meetingId,
      track: track ?? this.track,
      speakerKey: speakerKey ?? this.speakerKey,
      displayName: displayName ?? this.displayName,
      revision: revision ?? this.revision,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (meetingId.present) {
      map['meeting_id'] = Variable<String>(meetingId.value);
    }
    if (track.present) {
      map['track'] = Variable<String>(track.value);
    }
    if (speakerKey.present) {
      map['speaker_key'] = Variable<String>(speakerKey.value);
    }
    if (displayName.present) {
      map['display_name'] = Variable<String>(displayName.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MeetingSpeakerNamesCompanion(')
          ..write('meetingId: $meetingId, ')
          ..write('track: $track, ')
          ..write('speakerKey: $speakerKey, ')
          ..write('displayName: $displayName, ')
          ..write('revision: $revision, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class RetrievalChunks extends Table
    with TableInfo<RetrievalChunks, SourceChunkRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  RetrievalChunks(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _sourceIdMeta = const VerificationMeta(
    'sourceId',
  );
  late final GeneratedColumn<String> sourceId = GeneratedColumn<String>(
    'source_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _revisionMeta = const VerificationMeta(
    'revision',
  );
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
    'revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _chunkIndexMeta = const VerificationMeta(
    'chunkIndex',
  );
  late final GeneratedColumn<int> chunkIndex = GeneratedColumn<int>(
    'chunk_index',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (chunk_index >= 0)',
  );
  static const VerificationMeta _startCharMeta = const VerificationMeta(
    'startChar',
  );
  late final GeneratedColumn<int> startChar = GeneratedColumn<int>(
    'start_char',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _endCharMeta = const VerificationMeta(
    'endChar',
  );
  late final GeneratedColumn<int> endChar = GeneratedColumn<int>(
    'end_char',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _offsetStartMsMeta = const VerificationMeta(
    'offsetStartMs',
  );
  late final GeneratedColumn<int> offsetStartMs = GeneratedColumn<int>(
    'offset_start_ms',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _offsetEndMsMeta = const VerificationMeta(
    'offsetEndMs',
  );
  late final GeneratedColumn<int> offsetEndMs = GeneratedColumn<int>(
    'offset_end_ms',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _openEndMeta = const VerificationMeta(
    'openEnd',
  );
  late final GeneratedColumn<int> openEnd = GeneratedColumn<int>(
    'open_end',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'NOT NULL DEFAULT 0 CHECK (open_end IN (0, 1))',
    defaultValue: const CustomExpression('0'),
  );
  static const VerificationMeta _speakersMeta = const VerificationMeta(
    'speakers',
  );
  late final GeneratedColumn<String> speakers = GeneratedColumn<String>(
    'speakers',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _bodyMeta = const VerificationMeta('body');
  late final GeneratedColumn<String> body = GeneratedColumn<String>(
    'body',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _languagesMeta = const VerificationMeta(
    'languages',
  );
  late final GeneratedColumn<String> languages = GeneratedColumn<String>(
    'languages',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _speakerNamesMeta = const VerificationMeta(
    'speakerNames',
  );
  late final GeneratedColumn<String> speakerNames = GeneratedColumn<String>(
    'speaker_names',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  @override
  List<GeneratedColumn> get $columns => [
    sourceId,
    revision,
    chunkIndex,
    startChar,
    endChar,
    offsetStartMs,
    offsetEndMs,
    openEnd,
    speakers,
    body,
    languages,
    speakerNames,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'retrieval_chunks';
  @override
  VerificationContext validateIntegrity(
    Insertable<SourceChunkRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('source_id')) {
      context.handle(
        _sourceIdMeta,
        sourceId.isAcceptableOrUnknown(data['source_id']!, _sourceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceIdMeta);
    }
    if (data.containsKey('revision')) {
      context.handle(
        _revisionMeta,
        revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta),
      );
    } else if (isInserting) {
      context.missing(_revisionMeta);
    }
    if (data.containsKey('chunk_index')) {
      context.handle(
        _chunkIndexMeta,
        chunkIndex.isAcceptableOrUnknown(data['chunk_index']!, _chunkIndexMeta),
      );
    } else if (isInserting) {
      context.missing(_chunkIndexMeta);
    }
    if (data.containsKey('start_char')) {
      context.handle(
        _startCharMeta,
        startChar.isAcceptableOrUnknown(data['start_char']!, _startCharMeta),
      );
    } else if (isInserting) {
      context.missing(_startCharMeta);
    }
    if (data.containsKey('end_char')) {
      context.handle(
        _endCharMeta,
        endChar.isAcceptableOrUnknown(data['end_char']!, _endCharMeta),
      );
    } else if (isInserting) {
      context.missing(_endCharMeta);
    }
    if (data.containsKey('offset_start_ms')) {
      context.handle(
        _offsetStartMsMeta,
        offsetStartMs.isAcceptableOrUnknown(
          data['offset_start_ms']!,
          _offsetStartMsMeta,
        ),
      );
    }
    if (data.containsKey('offset_end_ms')) {
      context.handle(
        _offsetEndMsMeta,
        offsetEndMs.isAcceptableOrUnknown(
          data['offset_end_ms']!,
          _offsetEndMsMeta,
        ),
      );
    }
    if (data.containsKey('open_end')) {
      context.handle(
        _openEndMeta,
        openEnd.isAcceptableOrUnknown(data['open_end']!, _openEndMeta),
      );
    }
    if (data.containsKey('speakers')) {
      context.handle(
        _speakersMeta,
        speakers.isAcceptableOrUnknown(data['speakers']!, _speakersMeta),
      );
    } else if (isInserting) {
      context.missing(_speakersMeta);
    }
    if (data.containsKey('body')) {
      context.handle(
        _bodyMeta,
        body.isAcceptableOrUnknown(data['body']!, _bodyMeta),
      );
    } else if (isInserting) {
      context.missing(_bodyMeta);
    }
    if (data.containsKey('languages')) {
      context.handle(
        _languagesMeta,
        languages.isAcceptableOrUnknown(data['languages']!, _languagesMeta),
      );
    }
    if (data.containsKey('speaker_names')) {
      context.handle(
        _speakerNamesMeta,
        speakerNames.isAcceptableOrUnknown(
          data['speaker_names']!,
          _speakerNamesMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {sourceId, revision, chunkIndex};
  @override
  SourceChunkRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SourceChunkRow(
      sourceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_id'],
      )!,
      revision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}revision'],
      )!,
      chunkIndex: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}chunk_index'],
      )!,
      startChar: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}start_char'],
      )!,
      endChar: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}end_char'],
      )!,
      offsetStartMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}offset_start_ms'],
      ),
      offsetEndMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}offset_end_ms'],
      ),
      openEnd: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}open_end'],
      )!,
      speakers: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}speakers'],
      )!,
      body: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}body'],
      )!,
      languages: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}languages'],
      ),
      speakerNames: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}speaker_names'],
      ),
    );
  }

  @override
  RetrievalChunks createAlias(String alias) {
    return RetrievalChunks(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY(source_id, revision, chunk_index)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class SourceChunkRow extends DataClass implements Insertable<SourceChunkRow> {
  final String sourceId;
  final int revision;
  final int chunkIndex;
  final int startChar;
  final int endChar;
  final int? offsetStartMs;
  final int? offsetEndMs;
  final int openEnd;
  final String speakers;
  final String body;

  /// Known languages ("|ar|en|"): the provider-reported one, else the
  /// recording's configured ones. Null when unknown.
  final String? languages;

  /// Normalized names present in this current chunk, as a JSON list.
  final String? speakerNames;
  const SourceChunkRow({
    required this.sourceId,
    required this.revision,
    required this.chunkIndex,
    required this.startChar,
    required this.endChar,
    this.offsetStartMs,
    this.offsetEndMs,
    required this.openEnd,
    required this.speakers,
    required this.body,
    this.languages,
    this.speakerNames,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['source_id'] = Variable<String>(sourceId);
    map['revision'] = Variable<int>(revision);
    map['chunk_index'] = Variable<int>(chunkIndex);
    map['start_char'] = Variable<int>(startChar);
    map['end_char'] = Variable<int>(endChar);
    if (!nullToAbsent || offsetStartMs != null) {
      map['offset_start_ms'] = Variable<int>(offsetStartMs);
    }
    if (!nullToAbsent || offsetEndMs != null) {
      map['offset_end_ms'] = Variable<int>(offsetEndMs);
    }
    map['open_end'] = Variable<int>(openEnd);
    map['speakers'] = Variable<String>(speakers);
    map['body'] = Variable<String>(body);
    if (!nullToAbsent || languages != null) {
      map['languages'] = Variable<String>(languages);
    }
    if (!nullToAbsent || speakerNames != null) {
      map['speaker_names'] = Variable<String>(speakerNames);
    }
    return map;
  }

  RetrievalChunksCompanion toCompanion(bool nullToAbsent) {
    return RetrievalChunksCompanion(
      sourceId: Value(sourceId),
      revision: Value(revision),
      chunkIndex: Value(chunkIndex),
      startChar: Value(startChar),
      endChar: Value(endChar),
      offsetStartMs: offsetStartMs == null && nullToAbsent
          ? const Value.absent()
          : Value(offsetStartMs),
      offsetEndMs: offsetEndMs == null && nullToAbsent
          ? const Value.absent()
          : Value(offsetEndMs),
      openEnd: Value(openEnd),
      speakers: Value(speakers),
      body: Value(body),
      languages: languages == null && nullToAbsent
          ? const Value.absent()
          : Value(languages),
      speakerNames: speakerNames == null && nullToAbsent
          ? const Value.absent()
          : Value(speakerNames),
    );
  }

  factory SourceChunkRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SourceChunkRow(
      sourceId: serializer.fromJson<String>(json['source_id']),
      revision: serializer.fromJson<int>(json['revision']),
      chunkIndex: serializer.fromJson<int>(json['chunk_index']),
      startChar: serializer.fromJson<int>(json['start_char']),
      endChar: serializer.fromJson<int>(json['end_char']),
      offsetStartMs: serializer.fromJson<int?>(json['offset_start_ms']),
      offsetEndMs: serializer.fromJson<int?>(json['offset_end_ms']),
      openEnd: serializer.fromJson<int>(json['open_end']),
      speakers: serializer.fromJson<String>(json['speakers']),
      body: serializer.fromJson<String>(json['body']),
      languages: serializer.fromJson<String?>(json['languages']),
      speakerNames: serializer.fromJson<String?>(json['speaker_names']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'source_id': serializer.toJson<String>(sourceId),
      'revision': serializer.toJson<int>(revision),
      'chunk_index': serializer.toJson<int>(chunkIndex),
      'start_char': serializer.toJson<int>(startChar),
      'end_char': serializer.toJson<int>(endChar),
      'offset_start_ms': serializer.toJson<int?>(offsetStartMs),
      'offset_end_ms': serializer.toJson<int?>(offsetEndMs),
      'open_end': serializer.toJson<int>(openEnd),
      'speakers': serializer.toJson<String>(speakers),
      'body': serializer.toJson<String>(body),
      'languages': serializer.toJson<String?>(languages),
      'speaker_names': serializer.toJson<String?>(speakerNames),
    };
  }

  SourceChunkRow copyWith({
    String? sourceId,
    int? revision,
    int? chunkIndex,
    int? startChar,
    int? endChar,
    Value<int?> offsetStartMs = const Value.absent(),
    Value<int?> offsetEndMs = const Value.absent(),
    int? openEnd,
    String? speakers,
    String? body,
    Value<String?> languages = const Value.absent(),
    Value<String?> speakerNames = const Value.absent(),
  }) => SourceChunkRow(
    sourceId: sourceId ?? this.sourceId,
    revision: revision ?? this.revision,
    chunkIndex: chunkIndex ?? this.chunkIndex,
    startChar: startChar ?? this.startChar,
    endChar: endChar ?? this.endChar,
    offsetStartMs: offsetStartMs.present
        ? offsetStartMs.value
        : this.offsetStartMs,
    offsetEndMs: offsetEndMs.present ? offsetEndMs.value : this.offsetEndMs,
    openEnd: openEnd ?? this.openEnd,
    speakers: speakers ?? this.speakers,
    body: body ?? this.body,
    languages: languages.present ? languages.value : this.languages,
    speakerNames: speakerNames.present ? speakerNames.value : this.speakerNames,
  );
  SourceChunkRow copyWithCompanion(RetrievalChunksCompanion data) {
    return SourceChunkRow(
      sourceId: data.sourceId.present ? data.sourceId.value : this.sourceId,
      revision: data.revision.present ? data.revision.value : this.revision,
      chunkIndex: data.chunkIndex.present
          ? data.chunkIndex.value
          : this.chunkIndex,
      startChar: data.startChar.present ? data.startChar.value : this.startChar,
      endChar: data.endChar.present ? data.endChar.value : this.endChar,
      offsetStartMs: data.offsetStartMs.present
          ? data.offsetStartMs.value
          : this.offsetStartMs,
      offsetEndMs: data.offsetEndMs.present
          ? data.offsetEndMs.value
          : this.offsetEndMs,
      openEnd: data.openEnd.present ? data.openEnd.value : this.openEnd,
      speakers: data.speakers.present ? data.speakers.value : this.speakers,
      body: data.body.present ? data.body.value : this.body,
      languages: data.languages.present ? data.languages.value : this.languages,
      speakerNames: data.speakerNames.present
          ? data.speakerNames.value
          : this.speakerNames,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SourceChunkRow(')
          ..write('sourceId: $sourceId, ')
          ..write('revision: $revision, ')
          ..write('chunkIndex: $chunkIndex, ')
          ..write('startChar: $startChar, ')
          ..write('endChar: $endChar, ')
          ..write('offsetStartMs: $offsetStartMs, ')
          ..write('offsetEndMs: $offsetEndMs, ')
          ..write('openEnd: $openEnd, ')
          ..write('speakers: $speakers, ')
          ..write('body: $body, ')
          ..write('languages: $languages, ')
          ..write('speakerNames: $speakerNames')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    sourceId,
    revision,
    chunkIndex,
    startChar,
    endChar,
    offsetStartMs,
    offsetEndMs,
    openEnd,
    speakers,
    body,
    languages,
    speakerNames,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SourceChunkRow &&
          other.sourceId == this.sourceId &&
          other.revision == this.revision &&
          other.chunkIndex == this.chunkIndex &&
          other.startChar == this.startChar &&
          other.endChar == this.endChar &&
          other.offsetStartMs == this.offsetStartMs &&
          other.offsetEndMs == this.offsetEndMs &&
          other.openEnd == this.openEnd &&
          other.speakers == this.speakers &&
          other.body == this.body &&
          other.languages == this.languages &&
          other.speakerNames == this.speakerNames);
}

class RetrievalChunksCompanion extends UpdateCompanion<SourceChunkRow> {
  final Value<String> sourceId;
  final Value<int> revision;
  final Value<int> chunkIndex;
  final Value<int> startChar;
  final Value<int> endChar;
  final Value<int?> offsetStartMs;
  final Value<int?> offsetEndMs;
  final Value<int> openEnd;
  final Value<String> speakers;
  final Value<String> body;
  final Value<String?> languages;
  final Value<String?> speakerNames;
  final Value<int> rowid;
  const RetrievalChunksCompanion({
    this.sourceId = const Value.absent(),
    this.revision = const Value.absent(),
    this.chunkIndex = const Value.absent(),
    this.startChar = const Value.absent(),
    this.endChar = const Value.absent(),
    this.offsetStartMs = const Value.absent(),
    this.offsetEndMs = const Value.absent(),
    this.openEnd = const Value.absent(),
    this.speakers = const Value.absent(),
    this.body = const Value.absent(),
    this.languages = const Value.absent(),
    this.speakerNames = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RetrievalChunksCompanion.insert({
    required String sourceId,
    required int revision,
    required int chunkIndex,
    required int startChar,
    required int endChar,
    this.offsetStartMs = const Value.absent(),
    this.offsetEndMs = const Value.absent(),
    this.openEnd = const Value.absent(),
    required String speakers,
    required String body,
    this.languages = const Value.absent(),
    this.speakerNames = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : sourceId = Value(sourceId),
       revision = Value(revision),
       chunkIndex = Value(chunkIndex),
       startChar = Value(startChar),
       endChar = Value(endChar),
       speakers = Value(speakers),
       body = Value(body);
  static Insertable<SourceChunkRow> custom({
    Expression<String>? sourceId,
    Expression<int>? revision,
    Expression<int>? chunkIndex,
    Expression<int>? startChar,
    Expression<int>? endChar,
    Expression<int>? offsetStartMs,
    Expression<int>? offsetEndMs,
    Expression<int>? openEnd,
    Expression<String>? speakers,
    Expression<String>? body,
    Expression<String>? languages,
    Expression<String>? speakerNames,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (sourceId != null) 'source_id': sourceId,
      if (revision != null) 'revision': revision,
      if (chunkIndex != null) 'chunk_index': chunkIndex,
      if (startChar != null) 'start_char': startChar,
      if (endChar != null) 'end_char': endChar,
      if (offsetStartMs != null) 'offset_start_ms': offsetStartMs,
      if (offsetEndMs != null) 'offset_end_ms': offsetEndMs,
      if (openEnd != null) 'open_end': openEnd,
      if (speakers != null) 'speakers': speakers,
      if (body != null) 'body': body,
      if (languages != null) 'languages': languages,
      if (speakerNames != null) 'speaker_names': speakerNames,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RetrievalChunksCompanion copyWith({
    Value<String>? sourceId,
    Value<int>? revision,
    Value<int>? chunkIndex,
    Value<int>? startChar,
    Value<int>? endChar,
    Value<int?>? offsetStartMs,
    Value<int?>? offsetEndMs,
    Value<int>? openEnd,
    Value<String>? speakers,
    Value<String>? body,
    Value<String?>? languages,
    Value<String?>? speakerNames,
    Value<int>? rowid,
  }) {
    return RetrievalChunksCompanion(
      sourceId: sourceId ?? this.sourceId,
      revision: revision ?? this.revision,
      chunkIndex: chunkIndex ?? this.chunkIndex,
      startChar: startChar ?? this.startChar,
      endChar: endChar ?? this.endChar,
      offsetStartMs: offsetStartMs ?? this.offsetStartMs,
      offsetEndMs: offsetEndMs ?? this.offsetEndMs,
      openEnd: openEnd ?? this.openEnd,
      speakers: speakers ?? this.speakers,
      body: body ?? this.body,
      languages: languages ?? this.languages,
      speakerNames: speakerNames ?? this.speakerNames,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (sourceId.present) {
      map['source_id'] = Variable<String>(sourceId.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (chunkIndex.present) {
      map['chunk_index'] = Variable<int>(chunkIndex.value);
    }
    if (startChar.present) {
      map['start_char'] = Variable<int>(startChar.value);
    }
    if (endChar.present) {
      map['end_char'] = Variable<int>(endChar.value);
    }
    if (offsetStartMs.present) {
      map['offset_start_ms'] = Variable<int>(offsetStartMs.value);
    }
    if (offsetEndMs.present) {
      map['offset_end_ms'] = Variable<int>(offsetEndMs.value);
    }
    if (openEnd.present) {
      map['open_end'] = Variable<int>(openEnd.value);
    }
    if (speakers.present) {
      map['speakers'] = Variable<String>(speakers.value);
    }
    if (body.present) {
      map['body'] = Variable<String>(body.value);
    }
    if (languages.present) {
      map['languages'] = Variable<String>(languages.value);
    }
    if (speakerNames.present) {
      map['speaker_names'] = Variable<String>(speakerNames.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RetrievalChunksCompanion(')
          ..write('sourceId: $sourceId, ')
          ..write('revision: $revision, ')
          ..write('chunkIndex: $chunkIndex, ')
          ..write('startChar: $startChar, ')
          ..write('endChar: $endChar, ')
          ..write('offsetStartMs: $offsetStartMs, ')
          ..write('offsetEndMs: $offsetEndMs, ')
          ..write('openEnd: $openEnd, ')
          ..write('speakers: $speakers, ')
          ..write('body: $body, ')
          ..write('languages: $languages, ')
          ..write('speakerNames: $speakerNames, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class RetrievalFts extends Table
    with
        TableInfo<RetrievalFts, RetrievalFt>,
        VirtualTableInfo<RetrievalFts, RetrievalFt> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  RetrievalFts(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _bodyMeta = const VerificationMeta('body');
  late final GeneratedColumn<String> body = GeneratedColumn<String>(
    'body',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: '',
  );
  static const VerificationMeta _speakersMeta = const VerificationMeta(
    'speakers',
  );
  late final GeneratedColumn<String> speakers = GeneratedColumn<String>(
    'speakers',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: '',
  );
  static const VerificationMeta _sourceIdMeta = const VerificationMeta(
    'sourceId',
  );
  late final GeneratedColumn<String> sourceId = GeneratedColumn<String>(
    'source_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: '',
  );
  static const VerificationMeta _revisionMeta = const VerificationMeta(
    'revision',
  );
  late final GeneratedColumn<String> revision = GeneratedColumn<String>(
    'revision',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: '',
  );
  static const VerificationMeta _chunkIndexMeta = const VerificationMeta(
    'chunkIndex',
  );
  late final GeneratedColumn<String> chunkIndex = GeneratedColumn<String>(
    'chunk_index',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: '',
  );
  @override
  List<GeneratedColumn> get $columns => [
    body,
    speakers,
    sourceId,
    revision,
    chunkIndex,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'retrieval_fts';
  @override
  VerificationContext validateIntegrity(
    Insertable<RetrievalFt> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('body')) {
      context.handle(
        _bodyMeta,
        body.isAcceptableOrUnknown(data['body']!, _bodyMeta),
      );
    } else if (isInserting) {
      context.missing(_bodyMeta);
    }
    if (data.containsKey('speakers')) {
      context.handle(
        _speakersMeta,
        speakers.isAcceptableOrUnknown(data['speakers']!, _speakersMeta),
      );
    } else if (isInserting) {
      context.missing(_speakersMeta);
    }
    if (data.containsKey('source_id')) {
      context.handle(
        _sourceIdMeta,
        sourceId.isAcceptableOrUnknown(data['source_id']!, _sourceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceIdMeta);
    }
    if (data.containsKey('revision')) {
      context.handle(
        _revisionMeta,
        revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta),
      );
    } else if (isInserting) {
      context.missing(_revisionMeta);
    }
    if (data.containsKey('chunk_index')) {
      context.handle(
        _chunkIndexMeta,
        chunkIndex.isAcceptableOrUnknown(data['chunk_index']!, _chunkIndexMeta),
      );
    } else if (isInserting) {
      context.missing(_chunkIndexMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => const {};
  @override
  RetrievalFt map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return RetrievalFt(
      body: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}body'],
      )!,
      speakers: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}speakers'],
      )!,
      sourceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_id'],
      )!,
      revision: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}revision'],
      )!,
      chunkIndex: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}chunk_index'],
      )!,
    );
  }

  @override
  RetrievalFts createAlias(String alias) {
    return RetrievalFts(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
  @override
  String get moduleAndArgs =>
      'fts5(body, speakers, source_id UNINDEXED, revision UNINDEXED, chunk_index UNINDEXED, tokenize = \'porter unicode61 remove_diacritics 2\')';
}

class RetrievalFt extends DataClass implements Insertable<RetrievalFt> {
  final String body;
  final String speakers;
  final String sourceId;
  final String revision;
  final String chunkIndex;
  const RetrievalFt({
    required this.body,
    required this.speakers,
    required this.sourceId,
    required this.revision,
    required this.chunkIndex,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['body'] = Variable<String>(body);
    map['speakers'] = Variable<String>(speakers);
    map['source_id'] = Variable<String>(sourceId);
    map['revision'] = Variable<String>(revision);
    map['chunk_index'] = Variable<String>(chunkIndex);
    return map;
  }

  RetrievalFtsCompanion toCompanion(bool nullToAbsent) {
    return RetrievalFtsCompanion(
      body: Value(body),
      speakers: Value(speakers),
      sourceId: Value(sourceId),
      revision: Value(revision),
      chunkIndex: Value(chunkIndex),
    );
  }

  factory RetrievalFt.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return RetrievalFt(
      body: serializer.fromJson<String>(json['body']),
      speakers: serializer.fromJson<String>(json['speakers']),
      sourceId: serializer.fromJson<String>(json['source_id']),
      revision: serializer.fromJson<String>(json['revision']),
      chunkIndex: serializer.fromJson<String>(json['chunk_index']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'body': serializer.toJson<String>(body),
      'speakers': serializer.toJson<String>(speakers),
      'source_id': serializer.toJson<String>(sourceId),
      'revision': serializer.toJson<String>(revision),
      'chunk_index': serializer.toJson<String>(chunkIndex),
    };
  }

  RetrievalFt copyWith({
    String? body,
    String? speakers,
    String? sourceId,
    String? revision,
    String? chunkIndex,
  }) => RetrievalFt(
    body: body ?? this.body,
    speakers: speakers ?? this.speakers,
    sourceId: sourceId ?? this.sourceId,
    revision: revision ?? this.revision,
    chunkIndex: chunkIndex ?? this.chunkIndex,
  );
  RetrievalFt copyWithCompanion(RetrievalFtsCompanion data) {
    return RetrievalFt(
      body: data.body.present ? data.body.value : this.body,
      speakers: data.speakers.present ? data.speakers.value : this.speakers,
      sourceId: data.sourceId.present ? data.sourceId.value : this.sourceId,
      revision: data.revision.present ? data.revision.value : this.revision,
      chunkIndex: data.chunkIndex.present
          ? data.chunkIndex.value
          : this.chunkIndex,
    );
  }

  @override
  String toString() {
    return (StringBuffer('RetrievalFt(')
          ..write('body: $body, ')
          ..write('speakers: $speakers, ')
          ..write('sourceId: $sourceId, ')
          ..write('revision: $revision, ')
          ..write('chunkIndex: $chunkIndex')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(body, speakers, sourceId, revision, chunkIndex);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RetrievalFt &&
          other.body == this.body &&
          other.speakers == this.speakers &&
          other.sourceId == this.sourceId &&
          other.revision == this.revision &&
          other.chunkIndex == this.chunkIndex);
}

class RetrievalFtsCompanion extends UpdateCompanion<RetrievalFt> {
  final Value<String> body;
  final Value<String> speakers;
  final Value<String> sourceId;
  final Value<String> revision;
  final Value<String> chunkIndex;
  final Value<int> rowid;
  const RetrievalFtsCompanion({
    this.body = const Value.absent(),
    this.speakers = const Value.absent(),
    this.sourceId = const Value.absent(),
    this.revision = const Value.absent(),
    this.chunkIndex = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RetrievalFtsCompanion.insert({
    required String body,
    required String speakers,
    required String sourceId,
    required String revision,
    required String chunkIndex,
    this.rowid = const Value.absent(),
  }) : body = Value(body),
       speakers = Value(speakers),
       sourceId = Value(sourceId),
       revision = Value(revision),
       chunkIndex = Value(chunkIndex);
  static Insertable<RetrievalFt> custom({
    Expression<String>? body,
    Expression<String>? speakers,
    Expression<String>? sourceId,
    Expression<String>? revision,
    Expression<String>? chunkIndex,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (body != null) 'body': body,
      if (speakers != null) 'speakers': speakers,
      if (sourceId != null) 'source_id': sourceId,
      if (revision != null) 'revision': revision,
      if (chunkIndex != null) 'chunk_index': chunkIndex,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RetrievalFtsCompanion copyWith({
    Value<String>? body,
    Value<String>? speakers,
    Value<String>? sourceId,
    Value<String>? revision,
    Value<String>? chunkIndex,
    Value<int>? rowid,
  }) {
    return RetrievalFtsCompanion(
      body: body ?? this.body,
      speakers: speakers ?? this.speakers,
      sourceId: sourceId ?? this.sourceId,
      revision: revision ?? this.revision,
      chunkIndex: chunkIndex ?? this.chunkIndex,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (body.present) {
      map['body'] = Variable<String>(body.value);
    }
    if (speakers.present) {
      map['speakers'] = Variable<String>(speakers.value);
    }
    if (sourceId.present) {
      map['source_id'] = Variable<String>(sourceId.value);
    }
    if (revision.present) {
      map['revision'] = Variable<String>(revision.value);
    }
    if (chunkIndex.present) {
      map['chunk_index'] = Variable<String>(chunkIndex.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RetrievalFtsCompanion(')
          ..write('body: $body, ')
          ..write('speakers: $speakers, ')
          ..write('sourceId: $sourceId, ')
          ..write('revision: $revision, ')
          ..write('chunkIndex: $chunkIndex, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class DerivedIndexes extends Table
    with TableInfo<DerivedIndexes, DerivedIndexRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  DerivedIndexes(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL PRIMARY KEY',
  );
  static const VerificationMeta _versionMeta = const VerificationMeta(
    'version',
  );
  late final GeneratedColumn<String> version = GeneratedColumn<String>(
    'version',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [name, version];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'derived_indexes';
  @override
  VerificationContext validateIntegrity(
    Insertable<DerivedIndexRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('version')) {
      context.handle(
        _versionMeta,
        version.isAcceptableOrUnknown(data['version']!, _versionMeta),
      );
    } else if (isInserting) {
      context.missing(_versionMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {name};
  @override
  DerivedIndexRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DerivedIndexRow(
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      version: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}version'],
      )!,
    );
  }

  @override
  DerivedIndexes createAlias(String alias) {
    return DerivedIndexes(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
}

class DerivedIndexRow extends DataClass implements Insertable<DerivedIndexRow> {
  final String name;
  final String version;
  const DerivedIndexRow({required this.name, required this.version});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['name'] = Variable<String>(name);
    map['version'] = Variable<String>(version);
    return map;
  }

  DerivedIndexesCompanion toCompanion(bool nullToAbsent) {
    return DerivedIndexesCompanion(name: Value(name), version: Value(version));
  }

  factory DerivedIndexRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DerivedIndexRow(
      name: serializer.fromJson<String>(json['name']),
      version: serializer.fromJson<String>(json['version']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'name': serializer.toJson<String>(name),
      'version': serializer.toJson<String>(version),
    };
  }

  DerivedIndexRow copyWith({String? name, String? version}) => DerivedIndexRow(
    name: name ?? this.name,
    version: version ?? this.version,
  );
  DerivedIndexRow copyWithCompanion(DerivedIndexesCompanion data) {
    return DerivedIndexRow(
      name: data.name.present ? data.name.value : this.name,
      version: data.version.present ? data.version.value : this.version,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DerivedIndexRow(')
          ..write('name: $name, ')
          ..write('version: $version')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(name, version);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DerivedIndexRow &&
          other.name == this.name &&
          other.version == this.version);
}

class DerivedIndexesCompanion extends UpdateCompanion<DerivedIndexRow> {
  final Value<String> name;
  final Value<String> version;
  final Value<int> rowid;
  const DerivedIndexesCompanion({
    this.name = const Value.absent(),
    this.version = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DerivedIndexesCompanion.insert({
    required String name,
    required String version,
    this.rowid = const Value.absent(),
  }) : name = Value(name),
       version = Value(version);
  static Insertable<DerivedIndexRow> custom({
    Expression<String>? name,
    Expression<String>? version,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (name != null) 'name': name,
      if (version != null) 'version': version,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DerivedIndexesCompanion copyWith({
    Value<String>? name,
    Value<String>? version,
    Value<int>? rowid,
  }) {
    return DerivedIndexesCompanion(
      name: name ?? this.name,
      version: version ?? this.version,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (version.present) {
      map['version'] = Variable<String>(version.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DerivedIndexesCompanion(')
          ..write('name: $name, ')
          ..write('version: $version, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class DerivedIndexSkips extends Table
    with TableInfo<DerivedIndexSkips, DerivedIndexSkipRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  DerivedIndexSkips(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _sourceIdMeta = const VerificationMeta(
    'sourceId',
  );
  late final GeneratedColumn<String> sourceId = GeneratedColumn<String>(
    'source_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _revisionMeta = const VerificationMeta(
    'revision',
  );
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
    'revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _codeMeta = const VerificationMeta('code');
  late final GeneratedColumn<String> code = GeneratedColumn<String>(
    'code',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [sourceId, revision, code];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'derived_index_skips';
  @override
  VerificationContext validateIntegrity(
    Insertable<DerivedIndexSkipRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('source_id')) {
      context.handle(
        _sourceIdMeta,
        sourceId.isAcceptableOrUnknown(data['source_id']!, _sourceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceIdMeta);
    }
    if (data.containsKey('revision')) {
      context.handle(
        _revisionMeta,
        revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta),
      );
    } else if (isInserting) {
      context.missing(_revisionMeta);
    }
    if (data.containsKey('code')) {
      context.handle(
        _codeMeta,
        code.isAcceptableOrUnknown(data['code']!, _codeMeta),
      );
    } else if (isInserting) {
      context.missing(_codeMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {sourceId, revision};
  @override
  DerivedIndexSkipRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DerivedIndexSkipRow(
      sourceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_id'],
      )!,
      revision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}revision'],
      )!,
      code: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}code'],
      )!,
    );
  }

  @override
  DerivedIndexSkips createAlias(String alias) {
    return DerivedIndexSkips(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY(source_id, revision)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class DerivedIndexSkipRow extends DataClass
    implements Insertable<DerivedIndexSkipRow> {
  final String sourceId;
  final int revision;
  final String code;
  const DerivedIndexSkipRow({
    required this.sourceId,
    required this.revision,
    required this.code,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['source_id'] = Variable<String>(sourceId);
    map['revision'] = Variable<int>(revision);
    map['code'] = Variable<String>(code);
    return map;
  }

  DerivedIndexSkipsCompanion toCompanion(bool nullToAbsent) {
    return DerivedIndexSkipsCompanion(
      sourceId: Value(sourceId),
      revision: Value(revision),
      code: Value(code),
    );
  }

  factory DerivedIndexSkipRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DerivedIndexSkipRow(
      sourceId: serializer.fromJson<String>(json['source_id']),
      revision: serializer.fromJson<int>(json['revision']),
      code: serializer.fromJson<String>(json['code']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'source_id': serializer.toJson<String>(sourceId),
      'revision': serializer.toJson<int>(revision),
      'code': serializer.toJson<String>(code),
    };
  }

  DerivedIndexSkipRow copyWith({
    String? sourceId,
    int? revision,
    String? code,
  }) => DerivedIndexSkipRow(
    sourceId: sourceId ?? this.sourceId,
    revision: revision ?? this.revision,
    code: code ?? this.code,
  );
  DerivedIndexSkipRow copyWithCompanion(DerivedIndexSkipsCompanion data) {
    return DerivedIndexSkipRow(
      sourceId: data.sourceId.present ? data.sourceId.value : this.sourceId,
      revision: data.revision.present ? data.revision.value : this.revision,
      code: data.code.present ? data.code.value : this.code,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DerivedIndexSkipRow(')
          ..write('sourceId: $sourceId, ')
          ..write('revision: $revision, ')
          ..write('code: $code')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(sourceId, revision, code);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DerivedIndexSkipRow &&
          other.sourceId == this.sourceId &&
          other.revision == this.revision &&
          other.code == this.code);
}

class DerivedIndexSkipsCompanion extends UpdateCompanion<DerivedIndexSkipRow> {
  final Value<String> sourceId;
  final Value<int> revision;
  final Value<String> code;
  final Value<int> rowid;
  const DerivedIndexSkipsCompanion({
    this.sourceId = const Value.absent(),
    this.revision = const Value.absent(),
    this.code = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DerivedIndexSkipsCompanion.insert({
    required String sourceId,
    required int revision,
    required String code,
    this.rowid = const Value.absent(),
  }) : sourceId = Value(sourceId),
       revision = Value(revision),
       code = Value(code);
  static Insertable<DerivedIndexSkipRow> custom({
    Expression<String>? sourceId,
    Expression<int>? revision,
    Expression<String>? code,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (sourceId != null) 'source_id': sourceId,
      if (revision != null) 'revision': revision,
      if (code != null) 'code': code,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DerivedIndexSkipsCompanion copyWith({
    Value<String>? sourceId,
    Value<int>? revision,
    Value<String>? code,
    Value<int>? rowid,
  }) {
    return DerivedIndexSkipsCompanion(
      sourceId: sourceId ?? this.sourceId,
      revision: revision ?? this.revision,
      code: code ?? this.code,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (sourceId.present) {
      map['source_id'] = Variable<String>(sourceId.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (code.present) {
      map['code'] = Variable<String>(code.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DerivedIndexSkipsCompanion(')
          ..write('sourceId: $sourceId, ')
          ..write('revision: $revision, ')
          ..write('code: $code, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class EmbeddingPlans extends Table
    with TableInfo<EmbeddingPlans, EmbeddingPlan> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  EmbeddingPlans(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _generationIdMeta = const VerificationMeta(
    'generationId',
  );
  late final GeneratedColumn<String> generationId = GeneratedColumn<String>(
    'generation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL REFERENCES embedding_generations(id)',
  );
  static const VerificationMeta _sourceIdMeta = const VerificationMeta(
    'sourceId',
  );
  late final GeneratedColumn<String> sourceId = GeneratedColumn<String>(
    'source_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL REFERENCES source_heads(id)',
  );
  static const VerificationMeta _sourceRevisionMeta = const VerificationMeta(
    'sourceRevision',
  );
  late final GeneratedColumn<int> sourceRevision = GeneratedColumn<int>(
    'source_revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _contentHashMeta = const VerificationMeta(
    'contentHash',
  );
  late final GeneratedColumn<String> contentHash = GeneratedColumn<String>(
    'content_hash',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _manifestHashMeta = const VerificationMeta(
    'manifestHash',
  );
  late final GeneratedColumn<String> manifestHash = GeneratedColumn<String>(
    'manifest_hash',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _chunkCountMeta = const VerificationMeta(
    'chunkCount',
  );
  late final GeneratedColumn<int> chunkCount = GeneratedColumn<int>(
    'chunk_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (chunk_count > 0)',
  );
  @override
  List<GeneratedColumn> get $columns => [
    generationId,
    sourceId,
    sourceRevision,
    contentHash,
    manifestHash,
    chunkCount,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'embedding_plans';
  @override
  VerificationContext validateIntegrity(
    Insertable<EmbeddingPlan> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('generation_id')) {
      context.handle(
        _generationIdMeta,
        generationId.isAcceptableOrUnknown(
          data['generation_id']!,
          _generationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_generationIdMeta);
    }
    if (data.containsKey('source_id')) {
      context.handle(
        _sourceIdMeta,
        sourceId.isAcceptableOrUnknown(data['source_id']!, _sourceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceIdMeta);
    }
    if (data.containsKey('source_revision')) {
      context.handle(
        _sourceRevisionMeta,
        sourceRevision.isAcceptableOrUnknown(
          data['source_revision']!,
          _sourceRevisionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_sourceRevisionMeta);
    }
    if (data.containsKey('content_hash')) {
      context.handle(
        _contentHashMeta,
        contentHash.isAcceptableOrUnknown(
          data['content_hash']!,
          _contentHashMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_contentHashMeta);
    }
    if (data.containsKey('manifest_hash')) {
      context.handle(
        _manifestHashMeta,
        manifestHash.isAcceptableOrUnknown(
          data['manifest_hash']!,
          _manifestHashMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_manifestHashMeta);
    }
    if (data.containsKey('chunk_count')) {
      context.handle(
        _chunkCountMeta,
        chunkCount.isAcceptableOrUnknown(data['chunk_count']!, _chunkCountMeta),
      );
    } else if (isInserting) {
      context.missing(_chunkCountMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {generationId, sourceId};
  @override
  EmbeddingPlan map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return EmbeddingPlan(
      generationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}generation_id'],
      )!,
      sourceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_id'],
      )!,
      sourceRevision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}source_revision'],
      )!,
      contentHash: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}content_hash'],
      )!,
      manifestHash: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}manifest_hash'],
      )!,
      chunkCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}chunk_count'],
      )!,
    );
  }

  @override
  EmbeddingPlans createAlias(String alias) {
    return EmbeddingPlans(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY(generation_id, source_id)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class EmbeddingPlan extends DataClass implements Insertable<EmbeddingPlan> {
  final String generationId;
  final String sourceId;
  final int sourceRevision;
  final String contentHash;
  final String manifestHash;
  final int chunkCount;
  const EmbeddingPlan({
    required this.generationId,
    required this.sourceId,
    required this.sourceRevision,
    required this.contentHash,
    required this.manifestHash,
    required this.chunkCount,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['generation_id'] = Variable<String>(generationId);
    map['source_id'] = Variable<String>(sourceId);
    map['source_revision'] = Variable<int>(sourceRevision);
    map['content_hash'] = Variable<String>(contentHash);
    map['manifest_hash'] = Variable<String>(manifestHash);
    map['chunk_count'] = Variable<int>(chunkCount);
    return map;
  }

  EmbeddingPlansCompanion toCompanion(bool nullToAbsent) {
    return EmbeddingPlansCompanion(
      generationId: Value(generationId),
      sourceId: Value(sourceId),
      sourceRevision: Value(sourceRevision),
      contentHash: Value(contentHash),
      manifestHash: Value(manifestHash),
      chunkCount: Value(chunkCount),
    );
  }

  factory EmbeddingPlan.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return EmbeddingPlan(
      generationId: serializer.fromJson<String>(json['generation_id']),
      sourceId: serializer.fromJson<String>(json['source_id']),
      sourceRevision: serializer.fromJson<int>(json['source_revision']),
      contentHash: serializer.fromJson<String>(json['content_hash']),
      manifestHash: serializer.fromJson<String>(json['manifest_hash']),
      chunkCount: serializer.fromJson<int>(json['chunk_count']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'generation_id': serializer.toJson<String>(generationId),
      'source_id': serializer.toJson<String>(sourceId),
      'source_revision': serializer.toJson<int>(sourceRevision),
      'content_hash': serializer.toJson<String>(contentHash),
      'manifest_hash': serializer.toJson<String>(manifestHash),
      'chunk_count': serializer.toJson<int>(chunkCount),
    };
  }

  EmbeddingPlan copyWith({
    String? generationId,
    String? sourceId,
    int? sourceRevision,
    String? contentHash,
    String? manifestHash,
    int? chunkCount,
  }) => EmbeddingPlan(
    generationId: generationId ?? this.generationId,
    sourceId: sourceId ?? this.sourceId,
    sourceRevision: sourceRevision ?? this.sourceRevision,
    contentHash: contentHash ?? this.contentHash,
    manifestHash: manifestHash ?? this.manifestHash,
    chunkCount: chunkCount ?? this.chunkCount,
  );
  EmbeddingPlan copyWithCompanion(EmbeddingPlansCompanion data) {
    return EmbeddingPlan(
      generationId: data.generationId.present
          ? data.generationId.value
          : this.generationId,
      sourceId: data.sourceId.present ? data.sourceId.value : this.sourceId,
      sourceRevision: data.sourceRevision.present
          ? data.sourceRevision.value
          : this.sourceRevision,
      contentHash: data.contentHash.present
          ? data.contentHash.value
          : this.contentHash,
      manifestHash: data.manifestHash.present
          ? data.manifestHash.value
          : this.manifestHash,
      chunkCount: data.chunkCount.present
          ? data.chunkCount.value
          : this.chunkCount,
    );
  }

  @override
  String toString() {
    return (StringBuffer('EmbeddingPlan(')
          ..write('generationId: $generationId, ')
          ..write('sourceId: $sourceId, ')
          ..write('sourceRevision: $sourceRevision, ')
          ..write('contentHash: $contentHash, ')
          ..write('manifestHash: $manifestHash, ')
          ..write('chunkCount: $chunkCount')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    generationId,
    sourceId,
    sourceRevision,
    contentHash,
    manifestHash,
    chunkCount,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EmbeddingPlan &&
          other.generationId == this.generationId &&
          other.sourceId == this.sourceId &&
          other.sourceRevision == this.sourceRevision &&
          other.contentHash == this.contentHash &&
          other.manifestHash == this.manifestHash &&
          other.chunkCount == this.chunkCount);
}

class EmbeddingPlansCompanion extends UpdateCompanion<EmbeddingPlan> {
  final Value<String> generationId;
  final Value<String> sourceId;
  final Value<int> sourceRevision;
  final Value<String> contentHash;
  final Value<String> manifestHash;
  final Value<int> chunkCount;
  final Value<int> rowid;
  const EmbeddingPlansCompanion({
    this.generationId = const Value.absent(),
    this.sourceId = const Value.absent(),
    this.sourceRevision = const Value.absent(),
    this.contentHash = const Value.absent(),
    this.manifestHash = const Value.absent(),
    this.chunkCount = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  EmbeddingPlansCompanion.insert({
    required String generationId,
    required String sourceId,
    required int sourceRevision,
    required String contentHash,
    required String manifestHash,
    required int chunkCount,
    this.rowid = const Value.absent(),
  }) : generationId = Value(generationId),
       sourceId = Value(sourceId),
       sourceRevision = Value(sourceRevision),
       contentHash = Value(contentHash),
       manifestHash = Value(manifestHash),
       chunkCount = Value(chunkCount);
  static Insertable<EmbeddingPlan> custom({
    Expression<String>? generationId,
    Expression<String>? sourceId,
    Expression<int>? sourceRevision,
    Expression<String>? contentHash,
    Expression<String>? manifestHash,
    Expression<int>? chunkCount,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (generationId != null) 'generation_id': generationId,
      if (sourceId != null) 'source_id': sourceId,
      if (sourceRevision != null) 'source_revision': sourceRevision,
      if (contentHash != null) 'content_hash': contentHash,
      if (manifestHash != null) 'manifest_hash': manifestHash,
      if (chunkCount != null) 'chunk_count': chunkCount,
      if (rowid != null) 'rowid': rowid,
    });
  }

  EmbeddingPlansCompanion copyWith({
    Value<String>? generationId,
    Value<String>? sourceId,
    Value<int>? sourceRevision,
    Value<String>? contentHash,
    Value<String>? manifestHash,
    Value<int>? chunkCount,
    Value<int>? rowid,
  }) {
    return EmbeddingPlansCompanion(
      generationId: generationId ?? this.generationId,
      sourceId: sourceId ?? this.sourceId,
      sourceRevision: sourceRevision ?? this.sourceRevision,
      contentHash: contentHash ?? this.contentHash,
      manifestHash: manifestHash ?? this.manifestHash,
      chunkCount: chunkCount ?? this.chunkCount,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (generationId.present) {
      map['generation_id'] = Variable<String>(generationId.value);
    }
    if (sourceId.present) {
      map['source_id'] = Variable<String>(sourceId.value);
    }
    if (sourceRevision.present) {
      map['source_revision'] = Variable<int>(sourceRevision.value);
    }
    if (contentHash.present) {
      map['content_hash'] = Variable<String>(contentHash.value);
    }
    if (manifestHash.present) {
      map['manifest_hash'] = Variable<String>(manifestHash.value);
    }
    if (chunkCount.present) {
      map['chunk_count'] = Variable<int>(chunkCount.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('EmbeddingPlansCompanion(')
          ..write('generationId: $generationId, ')
          ..write('sourceId: $sourceId, ')
          ..write('sourceRevision: $sourceRevision, ')
          ..write('contentHash: $contentHash, ')
          ..write('manifestHash: $manifestHash, ')
          ..write('chunkCount: $chunkCount, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class EmbeddingSpans extends Table
    with TableInfo<EmbeddingSpans, EmbeddingSpan> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  EmbeddingSpans(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _generationIdMeta = const VerificationMeta(
    'generationId',
  );
  late final GeneratedColumn<String> generationId = GeneratedColumn<String>(
    'generation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _sourceIdMeta = const VerificationMeta(
    'sourceId',
  );
  late final GeneratedColumn<String> sourceId = GeneratedColumn<String>(
    'source_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _ordinalMeta = const VerificationMeta(
    'ordinal',
  );
  late final GeneratedColumn<int> ordinal = GeneratedColumn<int>(
    'ordinal',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (ordinal >= 0)',
  );
  static const VerificationMeta _partMeta = const VerificationMeta('part');
  late final GeneratedColumn<int> part = GeneratedColumn<int>(
    'part',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (part >= 0)',
  );
  static const VerificationMeta _startUtf16Meta = const VerificationMeta(
    'startUtf16',
  );
  late final GeneratedColumn<int> startUtf16 = GeneratedColumn<int>(
    'start_utf16',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (start_utf16 >= 0)',
  );
  static const VerificationMeta _endUtf16Meta = const VerificationMeta(
    'endUtf16',
  );
  late final GeneratedColumn<int> endUtf16 = GeneratedColumn<int>(
    'end_utf16',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (end_utf16 >= start_utf16)',
  );
  static const VerificationMeta _textHashMeta = const VerificationMeta(
    'textHash',
  );
  late final GeneratedColumn<String> textHash = GeneratedColumn<String>(
    'text_hash',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _preparedHashMeta = const VerificationMeta(
    'preparedHash',
  );
  late final GeneratedColumn<String> preparedHash = GeneratedColumn<String>(
    'prepared_hash',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _tokenCountMeta = const VerificationMeta(
    'tokenCount',
  );
  late final GeneratedColumn<int> tokenCount = GeneratedColumn<int>(
    'token_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (token_count > 0)',
  );
  static const VerificationMeta _vectorMeta = const VerificationMeta('vector');
  late final GeneratedColumn<String> vector = GeneratedColumn<String>(
    'vector',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  @override
  List<GeneratedColumn> get $columns => [
    generationId,
    sourceId,
    ordinal,
    part,
    startUtf16,
    endUtf16,
    textHash,
    preparedHash,
    tokenCount,
    vector,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'embedding_spans';
  @override
  VerificationContext validateIntegrity(
    Insertable<EmbeddingSpan> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('generation_id')) {
      context.handle(
        _generationIdMeta,
        generationId.isAcceptableOrUnknown(
          data['generation_id']!,
          _generationIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_generationIdMeta);
    }
    if (data.containsKey('source_id')) {
      context.handle(
        _sourceIdMeta,
        sourceId.isAcceptableOrUnknown(data['source_id']!, _sourceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceIdMeta);
    }
    if (data.containsKey('ordinal')) {
      context.handle(
        _ordinalMeta,
        ordinal.isAcceptableOrUnknown(data['ordinal']!, _ordinalMeta),
      );
    } else if (isInserting) {
      context.missing(_ordinalMeta);
    }
    if (data.containsKey('part')) {
      context.handle(
        _partMeta,
        part.isAcceptableOrUnknown(data['part']!, _partMeta),
      );
    } else if (isInserting) {
      context.missing(_partMeta);
    }
    if (data.containsKey('start_utf16')) {
      context.handle(
        _startUtf16Meta,
        startUtf16.isAcceptableOrUnknown(data['start_utf16']!, _startUtf16Meta),
      );
    } else if (isInserting) {
      context.missing(_startUtf16Meta);
    }
    if (data.containsKey('end_utf16')) {
      context.handle(
        _endUtf16Meta,
        endUtf16.isAcceptableOrUnknown(data['end_utf16']!, _endUtf16Meta),
      );
    } else if (isInserting) {
      context.missing(_endUtf16Meta);
    }
    if (data.containsKey('text_hash')) {
      context.handle(
        _textHashMeta,
        textHash.isAcceptableOrUnknown(data['text_hash']!, _textHashMeta),
      );
    } else if (isInserting) {
      context.missing(_textHashMeta);
    }
    if (data.containsKey('prepared_hash')) {
      context.handle(
        _preparedHashMeta,
        preparedHash.isAcceptableOrUnknown(
          data['prepared_hash']!,
          _preparedHashMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_preparedHashMeta);
    }
    if (data.containsKey('token_count')) {
      context.handle(
        _tokenCountMeta,
        tokenCount.isAcceptableOrUnknown(data['token_count']!, _tokenCountMeta),
      );
    } else if (isInserting) {
      context.missing(_tokenCountMeta);
    }
    if (data.containsKey('vector')) {
      context.handle(
        _vectorMeta,
        vector.isAcceptableOrUnknown(data['vector']!, _vectorMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {
    generationId,
    sourceId,
    ordinal,
    part,
  };
  @override
  EmbeddingSpan map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return EmbeddingSpan(
      generationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}generation_id'],
      )!,
      sourceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_id'],
      )!,
      ordinal: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}ordinal'],
      )!,
      part: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}part'],
      )!,
      startUtf16: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}start_utf16'],
      )!,
      endUtf16: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}end_utf16'],
      )!,
      textHash: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}text_hash'],
      )!,
      preparedHash: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}prepared_hash'],
      )!,
      tokenCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}token_count'],
      )!,
      vector: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}vector'],
      ),
    );
  }

  @override
  EmbeddingSpans createAlias(String alias) {
    return EmbeddingSpans(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY(generation_id, source_id, ordinal, part)',
    'FOREIGN KEY(generation_id, source_id)REFERENCES embedding_plans(generation_id, source_id)ON DELETE CASCADE',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class EmbeddingSpan extends DataClass implements Insertable<EmbeddingSpan> {
  final String generationId;
  final String sourceId;
  final int ordinal;
  final int part;
  final int startUtf16;
  final int endUtf16;
  final String textHash;
  final String preparedHash;
  final int tokenCount;
  final String? vector;
  const EmbeddingSpan({
    required this.generationId,
    required this.sourceId,
    required this.ordinal,
    required this.part,
    required this.startUtf16,
    required this.endUtf16,
    required this.textHash,
    required this.preparedHash,
    required this.tokenCount,
    this.vector,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['generation_id'] = Variable<String>(generationId);
    map['source_id'] = Variable<String>(sourceId);
    map['ordinal'] = Variable<int>(ordinal);
    map['part'] = Variable<int>(part);
    map['start_utf16'] = Variable<int>(startUtf16);
    map['end_utf16'] = Variable<int>(endUtf16);
    map['text_hash'] = Variable<String>(textHash);
    map['prepared_hash'] = Variable<String>(preparedHash);
    map['token_count'] = Variable<int>(tokenCount);
    if (!nullToAbsent || vector != null) {
      map['vector'] = Variable<String>(vector);
    }
    return map;
  }

  EmbeddingSpansCompanion toCompanion(bool nullToAbsent) {
    return EmbeddingSpansCompanion(
      generationId: Value(generationId),
      sourceId: Value(sourceId),
      ordinal: Value(ordinal),
      part: Value(part),
      startUtf16: Value(startUtf16),
      endUtf16: Value(endUtf16),
      textHash: Value(textHash),
      preparedHash: Value(preparedHash),
      tokenCount: Value(tokenCount),
      vector: vector == null && nullToAbsent
          ? const Value.absent()
          : Value(vector),
    );
  }

  factory EmbeddingSpan.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return EmbeddingSpan(
      generationId: serializer.fromJson<String>(json['generation_id']),
      sourceId: serializer.fromJson<String>(json['source_id']),
      ordinal: serializer.fromJson<int>(json['ordinal']),
      part: serializer.fromJson<int>(json['part']),
      startUtf16: serializer.fromJson<int>(json['start_utf16']),
      endUtf16: serializer.fromJson<int>(json['end_utf16']),
      textHash: serializer.fromJson<String>(json['text_hash']),
      preparedHash: serializer.fromJson<String>(json['prepared_hash']),
      tokenCount: serializer.fromJson<int>(json['token_count']),
      vector: serializer.fromJson<String?>(json['vector']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'generation_id': serializer.toJson<String>(generationId),
      'source_id': serializer.toJson<String>(sourceId),
      'ordinal': serializer.toJson<int>(ordinal),
      'part': serializer.toJson<int>(part),
      'start_utf16': serializer.toJson<int>(startUtf16),
      'end_utf16': serializer.toJson<int>(endUtf16),
      'text_hash': serializer.toJson<String>(textHash),
      'prepared_hash': serializer.toJson<String>(preparedHash),
      'token_count': serializer.toJson<int>(tokenCount),
      'vector': serializer.toJson<String?>(vector),
    };
  }

  EmbeddingSpan copyWith({
    String? generationId,
    String? sourceId,
    int? ordinal,
    int? part,
    int? startUtf16,
    int? endUtf16,
    String? textHash,
    String? preparedHash,
    int? tokenCount,
    Value<String?> vector = const Value.absent(),
  }) => EmbeddingSpan(
    generationId: generationId ?? this.generationId,
    sourceId: sourceId ?? this.sourceId,
    ordinal: ordinal ?? this.ordinal,
    part: part ?? this.part,
    startUtf16: startUtf16 ?? this.startUtf16,
    endUtf16: endUtf16 ?? this.endUtf16,
    textHash: textHash ?? this.textHash,
    preparedHash: preparedHash ?? this.preparedHash,
    tokenCount: tokenCount ?? this.tokenCount,
    vector: vector.present ? vector.value : this.vector,
  );
  EmbeddingSpan copyWithCompanion(EmbeddingSpansCompanion data) {
    return EmbeddingSpan(
      generationId: data.generationId.present
          ? data.generationId.value
          : this.generationId,
      sourceId: data.sourceId.present ? data.sourceId.value : this.sourceId,
      ordinal: data.ordinal.present ? data.ordinal.value : this.ordinal,
      part: data.part.present ? data.part.value : this.part,
      startUtf16: data.startUtf16.present
          ? data.startUtf16.value
          : this.startUtf16,
      endUtf16: data.endUtf16.present ? data.endUtf16.value : this.endUtf16,
      textHash: data.textHash.present ? data.textHash.value : this.textHash,
      preparedHash: data.preparedHash.present
          ? data.preparedHash.value
          : this.preparedHash,
      tokenCount: data.tokenCount.present
          ? data.tokenCount.value
          : this.tokenCount,
      vector: data.vector.present ? data.vector.value : this.vector,
    );
  }

  @override
  String toString() {
    return (StringBuffer('EmbeddingSpan(')
          ..write('generationId: $generationId, ')
          ..write('sourceId: $sourceId, ')
          ..write('ordinal: $ordinal, ')
          ..write('part: $part, ')
          ..write('startUtf16: $startUtf16, ')
          ..write('endUtf16: $endUtf16, ')
          ..write('textHash: $textHash, ')
          ..write('preparedHash: $preparedHash, ')
          ..write('tokenCount: $tokenCount, ')
          ..write('vector: $vector')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    generationId,
    sourceId,
    ordinal,
    part,
    startUtf16,
    endUtf16,
    textHash,
    preparedHash,
    tokenCount,
    vector,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EmbeddingSpan &&
          other.generationId == this.generationId &&
          other.sourceId == this.sourceId &&
          other.ordinal == this.ordinal &&
          other.part == this.part &&
          other.startUtf16 == this.startUtf16 &&
          other.endUtf16 == this.endUtf16 &&
          other.textHash == this.textHash &&
          other.preparedHash == this.preparedHash &&
          other.tokenCount == this.tokenCount &&
          other.vector == this.vector);
}

class EmbeddingSpansCompanion extends UpdateCompanion<EmbeddingSpan> {
  final Value<String> generationId;
  final Value<String> sourceId;
  final Value<int> ordinal;
  final Value<int> part;
  final Value<int> startUtf16;
  final Value<int> endUtf16;
  final Value<String> textHash;
  final Value<String> preparedHash;
  final Value<int> tokenCount;
  final Value<String?> vector;
  final Value<int> rowid;
  const EmbeddingSpansCompanion({
    this.generationId = const Value.absent(),
    this.sourceId = const Value.absent(),
    this.ordinal = const Value.absent(),
    this.part = const Value.absent(),
    this.startUtf16 = const Value.absent(),
    this.endUtf16 = const Value.absent(),
    this.textHash = const Value.absent(),
    this.preparedHash = const Value.absent(),
    this.tokenCount = const Value.absent(),
    this.vector = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  EmbeddingSpansCompanion.insert({
    required String generationId,
    required String sourceId,
    required int ordinal,
    required int part,
    required int startUtf16,
    required int endUtf16,
    required String textHash,
    required String preparedHash,
    required int tokenCount,
    this.vector = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : generationId = Value(generationId),
       sourceId = Value(sourceId),
       ordinal = Value(ordinal),
       part = Value(part),
       startUtf16 = Value(startUtf16),
       endUtf16 = Value(endUtf16),
       textHash = Value(textHash),
       preparedHash = Value(preparedHash),
       tokenCount = Value(tokenCount);
  static Insertable<EmbeddingSpan> custom({
    Expression<String>? generationId,
    Expression<String>? sourceId,
    Expression<int>? ordinal,
    Expression<int>? part,
    Expression<int>? startUtf16,
    Expression<int>? endUtf16,
    Expression<String>? textHash,
    Expression<String>? preparedHash,
    Expression<int>? tokenCount,
    Expression<String>? vector,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (generationId != null) 'generation_id': generationId,
      if (sourceId != null) 'source_id': sourceId,
      if (ordinal != null) 'ordinal': ordinal,
      if (part != null) 'part': part,
      if (startUtf16 != null) 'start_utf16': startUtf16,
      if (endUtf16 != null) 'end_utf16': endUtf16,
      if (textHash != null) 'text_hash': textHash,
      if (preparedHash != null) 'prepared_hash': preparedHash,
      if (tokenCount != null) 'token_count': tokenCount,
      if (vector != null) 'vector': vector,
      if (rowid != null) 'rowid': rowid,
    });
  }

  EmbeddingSpansCompanion copyWith({
    Value<String>? generationId,
    Value<String>? sourceId,
    Value<int>? ordinal,
    Value<int>? part,
    Value<int>? startUtf16,
    Value<int>? endUtf16,
    Value<String>? textHash,
    Value<String>? preparedHash,
    Value<int>? tokenCount,
    Value<String?>? vector,
    Value<int>? rowid,
  }) {
    return EmbeddingSpansCompanion(
      generationId: generationId ?? this.generationId,
      sourceId: sourceId ?? this.sourceId,
      ordinal: ordinal ?? this.ordinal,
      part: part ?? this.part,
      startUtf16: startUtf16 ?? this.startUtf16,
      endUtf16: endUtf16 ?? this.endUtf16,
      textHash: textHash ?? this.textHash,
      preparedHash: preparedHash ?? this.preparedHash,
      tokenCount: tokenCount ?? this.tokenCount,
      vector: vector ?? this.vector,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (generationId.present) {
      map['generation_id'] = Variable<String>(generationId.value);
    }
    if (sourceId.present) {
      map['source_id'] = Variable<String>(sourceId.value);
    }
    if (ordinal.present) {
      map['ordinal'] = Variable<int>(ordinal.value);
    }
    if (part.present) {
      map['part'] = Variable<int>(part.value);
    }
    if (startUtf16.present) {
      map['start_utf16'] = Variable<int>(startUtf16.value);
    }
    if (endUtf16.present) {
      map['end_utf16'] = Variable<int>(endUtf16.value);
    }
    if (textHash.present) {
      map['text_hash'] = Variable<String>(textHash.value);
    }
    if (preparedHash.present) {
      map['prepared_hash'] = Variable<String>(preparedHash.value);
    }
    if (tokenCount.present) {
      map['token_count'] = Variable<int>(tokenCount.value);
    }
    if (vector.present) {
      map['vector'] = Variable<String>(vector.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('EmbeddingSpansCompanion(')
          ..write('generationId: $generationId, ')
          ..write('sourceId: $sourceId, ')
          ..write('ordinal: $ordinal, ')
          ..write('part: $part, ')
          ..write('startUtf16: $startUtf16, ')
          ..write('endUtf16: $endUtf16, ')
          ..write('textHash: $textHash, ')
          ..write('preparedHash: $preparedHash, ')
          ..write('tokenCount: $tokenCount, ')
          ..write('vector: $vector, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$MemoryDatabase extends GeneratedDatabase {
  _$MemoryDatabase(QueryExecutor e) : super(e);
  $MemoryDatabaseManager get managers => $MemoryDatabaseManager(this);
  late final StoreMeta storeMeta = StoreMeta(this);
  late final MeetingRecords meetingRecords = MeetingRecords(this);
  late final SourceHeads sourceHeads = SourceHeads(this);
  late final SourceVersions sourceVersions = SourceVersions(this);
  late final PageHeads pageHeads = PageHeads(this);
  late final PageVersions pageVersions = PageVersions(this);
  late final SourceDependencies sourceDependencies = SourceDependencies(this);
  late final Index dependenciesBySource = Index(
    'dependencies_by_source',
    'CREATE INDEX dependencies_by_source ON source_dependencies (source_id)',
  );
  late final OperationReceipts operationReceipts = OperationReceipts(this);
  late final OutboxJobs outboxJobs = OutboxJobs(this);
  late final Index jobsByStatus = Index(
    'jobs_by_status',
    'CREATE INDEX jobs_by_status ON outbox_jobs (status, commit_sequence)',
  );
  late final LifecycleEvents lifecycleEvents = LifecycleEvents(this);
  late final EmbeddingProfiles embeddingProfiles = EmbeddingProfiles(this);
  late final EmbeddingGenerations embeddingGenerations = EmbeddingGenerations(
    this,
  );
  late final EmbeddingVectors embeddingVectors = EmbeddingVectors(this);
  late final EmbeddingActive embeddingActive = EmbeddingActive(this);
  late final Index embeddingVectorsBySource = Index(
    'embedding_vectors_by_source',
    'CREATE INDEX embedding_vectors_by_source ON embedding_vectors (source_id)',
  );
  late final SynthesisState synthesisState = SynthesisState(this);
  late final SynthesisProgress synthesisProgress = SynthesisProgress(this);
  late final SynthesisStageAdmissions synthesisStageAdmissions =
      SynthesisStageAdmissions(this);
  late final ArchiveIdentity archiveIdentity = ArchiveIdentity(this);
  late final MeetingSpeakerNames meetingSpeakerNames = MeetingSpeakerNames(
    this,
  );
  late final RetrievalChunks retrievalChunks = RetrievalChunks(this);
  late final RetrievalFts retrievalFts = RetrievalFts(this);
  late final DerivedIndexes derivedIndexes = DerivedIndexes(this);
  late final DerivedIndexSkips derivedIndexSkips = DerivedIndexSkips(this);
  late final EmbeddingPlans embeddingPlans = EmbeddingPlans(this);
  late final Index embeddingPlansBySource = Index(
    'embedding_plans_by_source',
    'CREATE INDEX embedding_plans_by_source ON embedding_plans (source_id)',
  );
  late final EmbeddingSpans embeddingSpans = EmbeddingSpans(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    storeMeta,
    meetingRecords,
    sourceHeads,
    sourceVersions,
    pageHeads,
    pageVersions,
    sourceDependencies,
    dependenciesBySource,
    operationReceipts,
    outboxJobs,
    jobsByStatus,
    lifecycleEvents,
    embeddingProfiles,
    embeddingGenerations,
    embeddingVectors,
    embeddingActive,
    embeddingVectorsBySource,
    synthesisState,
    synthesisProgress,
    synthesisStageAdmissions,
    archiveIdentity,
    meetingSpeakerNames,
    retrievalChunks,
    retrievalFts,
    derivedIndexes,
    derivedIndexSkips,
    embeddingPlans,
    embeddingPlansBySource,
    embeddingSpans,
  ];
  @override
  StreamQueryUpdateRules get streamUpdateRules => const StreamQueryUpdateRules([
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'meeting_records',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('meeting_speaker_names', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'embedding_plans',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('embedding_spans', kind: UpdateKind.delete)],
    ),
  ]);
}

typedef $StoreMetaCreateCompanionBuilder =
    StoreMetaCompanion Function({
      Value<int> id,
      Value<int> sequence,
      Value<int> policyVersion,
    });
typedef $StoreMetaUpdateCompanionBuilder =
    StoreMetaCompanion Function({
      Value<int> id,
      Value<int> sequence,
      Value<int> policyVersion,
    });

class $StoreMetaFilterComposer extends Composer<_$MemoryDatabase, StoreMeta> {
  $StoreMetaFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sequence => $composableBuilder(
    column: $table.sequence,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get policyVersion => $composableBuilder(
    column: $table.policyVersion,
    builder: (column) => ColumnFilters(column),
  );
}

class $StoreMetaOrderingComposer extends Composer<_$MemoryDatabase, StoreMeta> {
  $StoreMetaOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sequence => $composableBuilder(
    column: $table.sequence,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get policyVersion => $composableBuilder(
    column: $table.policyVersion,
    builder: (column) => ColumnOrderings(column),
  );
}

class $StoreMetaAnnotationComposer
    extends Composer<_$MemoryDatabase, StoreMeta> {
  $StoreMetaAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get sequence =>
      $composableBuilder(column: $table.sequence, builder: (column) => column);

  GeneratedColumn<int> get policyVersion => $composableBuilder(
    column: $table.policyVersion,
    builder: (column) => column,
  );
}

class $StoreMetaTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          StoreMeta,
          StoreMetaData,
          $StoreMetaFilterComposer,
          $StoreMetaOrderingComposer,
          $StoreMetaAnnotationComposer,
          $StoreMetaCreateCompanionBuilder,
          $StoreMetaUpdateCompanionBuilder,
          (
            StoreMetaData,
            BaseReferences<_$MemoryDatabase, StoreMeta, StoreMetaData>,
          ),
          StoreMetaData,
          PrefetchHooks Function()
        > {
  $StoreMetaTableManager(_$MemoryDatabase db, StoreMeta table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $StoreMetaFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $StoreMetaOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $StoreMetaAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<int> sequence = const Value.absent(),
                Value<int> policyVersion = const Value.absent(),
              }) => StoreMetaCompanion(
                id: id,
                sequence: sequence,
                policyVersion: policyVersion,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<int> sequence = const Value.absent(),
                Value<int> policyVersion = const Value.absent(),
              }) => StoreMetaCompanion.insert(
                id: id,
                sequence: sequence,
                policyVersion: policyVersion,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<StoreMeta, StoreMetaData>(table),
                  BaseReferences<_$MemoryDatabase, StoreMeta, StoreMetaData>(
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

typedef $StoreMetaProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      StoreMeta,
      StoreMetaData,
      $StoreMetaFilterComposer,
      $StoreMetaOrderingComposer,
      $StoreMetaAnnotationComposer,
      $StoreMetaCreateCompanionBuilder,
      $StoreMetaUpdateCompanionBuilder,
      (
        StoreMetaData,
        BaseReferences<_$MemoryDatabase, StoreMeta, StoreMetaData>,
      ),
      StoreMetaData,
      PrefetchHooks Function()
    >;
typedef $MeetingRecordsCreateCompanionBuilder =
    MeetingRecordsCompanion Function({
      required String id,
      required String payload,
      Value<int> rowid,
    });
typedef $MeetingRecordsUpdateCompanionBuilder =
    MeetingRecordsCompanion Function({
      Value<String> id,
      Value<String> payload,
      Value<int> rowid,
    });

final class $MeetingRecordsReferences
    extends BaseReferences<_$MemoryDatabase, MeetingRecords, MeetingRecord> {
  $MeetingRecordsReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<SourceHeads, List<SourceHead>>
  _sourceHeadsRefsTable(_$MemoryDatabase db) => MultiTypedResultKey.fromTable(
    db.sourceHeads,
    aliasName: 'meeting_records__id__source_heads__meeting_id',
  );

  $SourceHeadsProcessedTableManager get sourceHeadsRefs {
    final manager = $SourceHeadsTableManager(
      $_db,
      $_db.sourceHeads,
    ).filter((f) => f.meetingId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_sourceHeadsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<MeetingSpeakerNames, List<MeetingSpeakerNameRow>>
  _meetingSpeakerNamesRefsTable(_$MemoryDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.meetingSpeakerNames,
        aliasName: 'meeting_records__id__meeting_speaker_names__meeting_id',
      );

  $MeetingSpeakerNamesProcessedTableManager get meetingSpeakerNamesRefs {
    final manager = $MeetingSpeakerNamesTableManager(
      $_db,
      $_db.meetingSpeakerNames,
    ).filter((f) => f.meetingId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(
      _meetingSpeakerNamesRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $MeetingRecordsFilterComposer
    extends Composer<_$MemoryDatabase, MeetingRecords> {
  $MeetingRecordsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> sourceHeadsRefs(
    Expression<bool> Function($SourceHeadsFilterComposer f) f,
  ) {
    final $SourceHeadsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.sourceHeads,
      getReferencedColumn: (t) => t.meetingId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceHeadsFilterComposer(
            $db: $db,
            $table: $db.sourceHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> meetingSpeakerNamesRefs(
    Expression<bool> Function($MeetingSpeakerNamesFilterComposer f) f,
  ) {
    final $MeetingSpeakerNamesFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.meetingSpeakerNames,
      getReferencedColumn: (t) => t.meetingId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $MeetingSpeakerNamesFilterComposer(
            $db: $db,
            $table: $db.meetingSpeakerNames,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $MeetingRecordsOrderingComposer
    extends Composer<_$MemoryDatabase, MeetingRecords> {
  $MeetingRecordsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );
}

class $MeetingRecordsAnnotationComposer
    extends Composer<_$MemoryDatabase, MeetingRecords> {
  $MeetingRecordsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);

  Expression<T> sourceHeadsRefs<T extends Object>(
    Expression<T> Function($SourceHeadsAnnotationComposer a) f,
  ) {
    final $SourceHeadsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.sourceHeads,
      getReferencedColumn: (t) => t.meetingId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceHeadsAnnotationComposer(
            $db: $db,
            $table: $db.sourceHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> meetingSpeakerNamesRefs<T extends Object>(
    Expression<T> Function($MeetingSpeakerNamesAnnotationComposer a) f,
  ) {
    final $MeetingSpeakerNamesAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.meetingSpeakerNames,
      getReferencedColumn: (t) => t.meetingId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $MeetingSpeakerNamesAnnotationComposer(
            $db: $db,
            $table: $db.meetingSpeakerNames,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $MeetingRecordsTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          MeetingRecords,
          MeetingRecord,
          $MeetingRecordsFilterComposer,
          $MeetingRecordsOrderingComposer,
          $MeetingRecordsAnnotationComposer,
          $MeetingRecordsCreateCompanionBuilder,
          $MeetingRecordsUpdateCompanionBuilder,
          (MeetingRecord, $MeetingRecordsReferences),
          MeetingRecord,
          PrefetchHooks Function({
            bool sourceHeadsRefs,
            bool meetingSpeakerNamesRefs,
          })
        > {
  $MeetingRecordsTableManager(_$MemoryDatabase db, MeetingRecords table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $MeetingRecordsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $MeetingRecordsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $MeetingRecordsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> payload = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => MeetingRecordsCompanion(
                id: id,
                payload: payload,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String payload,
                Value<int> rowid = const Value.absent(),
              }) => MeetingRecordsCompanion.insert(
                id: id,
                payload: payload,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<MeetingRecords, MeetingRecord>(table),
                  $MeetingRecordsReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({sourceHeadsRefs = false, meetingSpeakerNamesRefs = false}) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (sourceHeadsRefs) db.sourceHeads,
                    if (meetingSpeakerNamesRefs) db.meetingSpeakerNames,
                  ],
                  addJoins: null,
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (sourceHeadsRefs)
                        await $_getPrefetchedDataByColumns<
                          MeetingRecord,
                          MeetingRecords,
                          SourceHead,
                          SourceHeads
                        >(
                          currentTable: table,
                          referencedTable: $MeetingRecordsReferences
                              ._sourceHeadsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $MeetingRecordsReferences(
                                db,
                                table,
                                p0,
                              ).sourceHeadsRefs,
                          currentColumn: 'id',
                          referencedColumn: 'meeting_id',
                          typedResults: items,
                        ),
                      if (meetingSpeakerNamesRefs)
                        await $_getPrefetchedDataByColumns<
                          MeetingRecord,
                          MeetingRecords,
                          MeetingSpeakerNameRow,
                          MeetingSpeakerNames
                        >(
                          currentTable: table,
                          referencedTable: $MeetingRecordsReferences
                              ._meetingSpeakerNamesRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $MeetingRecordsReferences(
                                db,
                                table,
                                p0,
                              ).meetingSpeakerNamesRefs,
                          currentColumn: 'id',
                          referencedColumn: 'meeting_id',
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $MeetingRecordsProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      MeetingRecords,
      MeetingRecord,
      $MeetingRecordsFilterComposer,
      $MeetingRecordsOrderingComposer,
      $MeetingRecordsAnnotationComposer,
      $MeetingRecordsCreateCompanionBuilder,
      $MeetingRecordsUpdateCompanionBuilder,
      (MeetingRecord, $MeetingRecordsReferences),
      MeetingRecord,
      PrefetchHooks Function({
        bool sourceHeadsRefs,
        bool meetingSpeakerNamesRefs,
      })
    >;
typedef $SourceHeadsCreateCompanionBuilder =
    SourceHeadsCompanion Function({
      required String id,
      required String kind,
      Value<String?> meetingId,
      required int revision,
      required int generation,
      required String state,
      Value<int> rowid,
    });
typedef $SourceHeadsUpdateCompanionBuilder =
    SourceHeadsCompanion Function({
      Value<String> id,
      Value<String> kind,
      Value<String?> meetingId,
      Value<int> revision,
      Value<int> generation,
      Value<String> state,
      Value<int> rowid,
    });

final class $SourceHeadsReferences
    extends BaseReferences<_$MemoryDatabase, SourceHeads, SourceHead> {
  $SourceHeadsReferences(super.$_db, super.$_table, super.$_typedResult);

  static MeetingRecords _meetingIdTable(_$MemoryDatabase db) => db
      .meetingRecords
      .createAlias('source_heads__meeting_id__meeting_records__id');

  $MeetingRecordsProcessedTableManager? get meetingId {
    final $_column = $_itemColumn<String>('meeting_id');
    if ($_column == null) return null;
    final manager = $MeetingRecordsTableManager(
      $_db,
      $_db.meetingRecords,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_meetingIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static MultiTypedResultKey<SourceVersions, List<SourceVersion>>
  _sourceVersionsRefsTable(_$MemoryDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.sourceVersions,
        aliasName: 'source_heads__id__source_versions__source_id',
      );

  $SourceVersionsProcessedTableManager get sourceVersionsRefs {
    final manager = $SourceVersionsTableManager(
      $_db,
      $_db.sourceVersions,
    ).filter((f) => f.sourceId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_sourceVersionsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<SourceDependencies, List<SourceDependency>>
  _sourceDependenciesRefsTable(_$MemoryDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.sourceDependencies,
        aliasName: 'source_heads__id__source_dependencies__source_id',
      );

  $SourceDependenciesProcessedTableManager get sourceDependenciesRefs {
    final manager = $SourceDependenciesTableManager(
      $_db,
      $_db.sourceDependencies,
    ).filter((f) => f.sourceId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(
      _sourceDependenciesRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<LifecycleEvents, List<LifecycleEvent>>
  _lifecycleEventsRefsTable(_$MemoryDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.lifecycleEvents,
        aliasName: 'source_heads__id__lifecycle_events__source_id',
      );

  $LifecycleEventsProcessedTableManager get lifecycleEventsRefs {
    final manager = $LifecycleEventsTableManager(
      $_db,
      $_db.lifecycleEvents,
    ).filter((f) => f.sourceId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(
      _lifecycleEventsRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<EmbeddingVectors, List<EmbeddingVector>>
  _embeddingVectorsRefsTable(_$MemoryDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.embeddingVectors,
        aliasName: 'source_heads__id__embedding_vectors__source_id',
      );

  $EmbeddingVectorsProcessedTableManager get embeddingVectorsRefs {
    final manager = $EmbeddingVectorsTableManager(
      $_db,
      $_db.embeddingVectors,
    ).filter((f) => f.sourceId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(
      _embeddingVectorsRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<EmbeddingPlans, List<EmbeddingPlan>>
  _embeddingPlansRefsTable(_$MemoryDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.embeddingPlans,
        aliasName: 'source_heads__id__embedding_plans__source_id',
      );

  $EmbeddingPlansProcessedTableManager get embeddingPlansRefs {
    final manager = $EmbeddingPlansTableManager(
      $_db,
      $_db.embeddingPlans,
    ).filter((f) => f.sourceId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_embeddingPlansRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $SourceHeadsFilterComposer
    extends Composer<_$MemoryDatabase, SourceHeads> {
  $SourceHeadsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get generation => $composableBuilder(
    column: $table.generation,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnFilters(column),
  );

  $MeetingRecordsFilterComposer get meetingId {
    final $MeetingRecordsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.meetingId,
      referencedTable: $db.meetingRecords,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $MeetingRecordsFilterComposer(
            $db: $db,
            $table: $db.meetingRecords,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<bool> sourceVersionsRefs(
    Expression<bool> Function($SourceVersionsFilterComposer f) f,
  ) {
    final $SourceVersionsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.sourceVersions,
      getReferencedColumn: (t) => t.sourceId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceVersionsFilterComposer(
            $db: $db,
            $table: $db.sourceVersions,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> sourceDependenciesRefs(
    Expression<bool> Function($SourceDependenciesFilterComposer f) f,
  ) {
    final $SourceDependenciesFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.sourceDependencies,
      getReferencedColumn: (t) => t.sourceId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceDependenciesFilterComposer(
            $db: $db,
            $table: $db.sourceDependencies,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> lifecycleEventsRefs(
    Expression<bool> Function($LifecycleEventsFilterComposer f) f,
  ) {
    final $LifecycleEventsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.lifecycleEvents,
      getReferencedColumn: (t) => t.sourceId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $LifecycleEventsFilterComposer(
            $db: $db,
            $table: $db.lifecycleEvents,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> embeddingVectorsRefs(
    Expression<bool> Function($EmbeddingVectorsFilterComposer f) f,
  ) {
    final $EmbeddingVectorsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.embeddingVectors,
      getReferencedColumn: (t) => t.sourceId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingVectorsFilterComposer(
            $db: $db,
            $table: $db.embeddingVectors,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> embeddingPlansRefs(
    Expression<bool> Function($EmbeddingPlansFilterComposer f) f,
  ) {
    final $EmbeddingPlansFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.embeddingPlans,
      getReferencedColumn: (t) => t.sourceId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingPlansFilterComposer(
            $db: $db,
            $table: $db.embeddingPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $SourceHeadsOrderingComposer
    extends Composer<_$MemoryDatabase, SourceHeads> {
  $SourceHeadsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get generation => $composableBuilder(
    column: $table.generation,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnOrderings(column),
  );

  $MeetingRecordsOrderingComposer get meetingId {
    final $MeetingRecordsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.meetingId,
      referencedTable: $db.meetingRecords,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $MeetingRecordsOrderingComposer(
            $db: $db,
            $table: $db.meetingRecords,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SourceHeadsAnnotationComposer
    extends Composer<_$MemoryDatabase, SourceHeads> {
  $SourceHeadsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<int> get generation => $composableBuilder(
    column: $table.generation,
    builder: (column) => column,
  );

  GeneratedColumn<String> get state =>
      $composableBuilder(column: $table.state, builder: (column) => column);

  $MeetingRecordsAnnotationComposer get meetingId {
    final $MeetingRecordsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.meetingId,
      referencedTable: $db.meetingRecords,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $MeetingRecordsAnnotationComposer(
            $db: $db,
            $table: $db.meetingRecords,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<T> sourceVersionsRefs<T extends Object>(
    Expression<T> Function($SourceVersionsAnnotationComposer a) f,
  ) {
    final $SourceVersionsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.sourceVersions,
      getReferencedColumn: (t) => t.sourceId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceVersionsAnnotationComposer(
            $db: $db,
            $table: $db.sourceVersions,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> sourceDependenciesRefs<T extends Object>(
    Expression<T> Function($SourceDependenciesAnnotationComposer a) f,
  ) {
    final $SourceDependenciesAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.sourceDependencies,
      getReferencedColumn: (t) => t.sourceId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceDependenciesAnnotationComposer(
            $db: $db,
            $table: $db.sourceDependencies,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> lifecycleEventsRefs<T extends Object>(
    Expression<T> Function($LifecycleEventsAnnotationComposer a) f,
  ) {
    final $LifecycleEventsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.lifecycleEvents,
      getReferencedColumn: (t) => t.sourceId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $LifecycleEventsAnnotationComposer(
            $db: $db,
            $table: $db.lifecycleEvents,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> embeddingVectorsRefs<T extends Object>(
    Expression<T> Function($EmbeddingVectorsAnnotationComposer a) f,
  ) {
    final $EmbeddingVectorsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.embeddingVectors,
      getReferencedColumn: (t) => t.sourceId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingVectorsAnnotationComposer(
            $db: $db,
            $table: $db.embeddingVectors,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> embeddingPlansRefs<T extends Object>(
    Expression<T> Function($EmbeddingPlansAnnotationComposer a) f,
  ) {
    final $EmbeddingPlansAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.embeddingPlans,
      getReferencedColumn: (t) => t.sourceId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingPlansAnnotationComposer(
            $db: $db,
            $table: $db.embeddingPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $SourceHeadsTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          SourceHeads,
          SourceHead,
          $SourceHeadsFilterComposer,
          $SourceHeadsOrderingComposer,
          $SourceHeadsAnnotationComposer,
          $SourceHeadsCreateCompanionBuilder,
          $SourceHeadsUpdateCompanionBuilder,
          (SourceHead, $SourceHeadsReferences),
          SourceHead,
          PrefetchHooks Function({
            bool meetingId,
            bool sourceVersionsRefs,
            bool sourceDependenciesRefs,
            bool lifecycleEventsRefs,
            bool embeddingVectorsRefs,
            bool embeddingPlansRefs,
          })
        > {
  $SourceHeadsTableManager(_$MemoryDatabase db, SourceHeads table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $SourceHeadsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $SourceHeadsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $SourceHeadsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<String?> meetingId = const Value.absent(),
                Value<int> revision = const Value.absent(),
                Value<int> generation = const Value.absent(),
                Value<String> state = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SourceHeadsCompanion(
                id: id,
                kind: kind,
                meetingId: meetingId,
                revision: revision,
                generation: generation,
                state: state,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String kind,
                Value<String?> meetingId = const Value.absent(),
                required int revision,
                required int generation,
                required String state,
                Value<int> rowid = const Value.absent(),
              }) => SourceHeadsCompanion.insert(
                id: id,
                kind: kind,
                meetingId: meetingId,
                revision: revision,
                generation: generation,
                state: state,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<SourceHeads, SourceHead>(table),
                  $SourceHeadsReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({
                meetingId = false,
                sourceVersionsRefs = false,
                sourceDependenciesRefs = false,
                lifecycleEventsRefs = false,
                embeddingVectorsRefs = false,
                embeddingPlansRefs = false,
              }) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (sourceVersionsRefs) db.sourceVersions,
                    if (sourceDependenciesRefs) db.sourceDependencies,
                    if (lifecycleEventsRefs) db.lifecycleEvents,
                    if (embeddingVectorsRefs) db.embeddingVectors,
                    if (embeddingPlansRefs) db.embeddingPlans,
                  ],
                  addJoins:
                      <
                        T extends TableManagerState<
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic
                        >
                      >(state) {
                        if (meetingId) {
                          state =
                              state.withJoin(
                                    currentTable: table,
                                    currentColumn: table.meetingId,
                                    referencedTable: $SourceHeadsReferences
                                        ._meetingIdTable(db),
                                    referencedColumn: $SourceHeadsReferences
                                        ._meetingIdTable(db)
                                        .id,
                                  )
                                  as T;
                        }

                        return state;
                      },
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (sourceVersionsRefs)
                        await $_getPrefetchedDataByColumns<
                          SourceHead,
                          SourceHeads,
                          SourceVersion,
                          SourceVersions
                        >(
                          currentTable: table,
                          referencedTable: $SourceHeadsReferences
                              ._sourceVersionsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $SourceHeadsReferences(
                                db,
                                table,
                                p0,
                              ).sourceVersionsRefs,
                          currentColumn: 'id',
                          referencedColumn: 'source_id',
                          typedResults: items,
                        ),
                      if (sourceDependenciesRefs)
                        await $_getPrefetchedDataByColumns<
                          SourceHead,
                          SourceHeads,
                          SourceDependency,
                          SourceDependencies
                        >(
                          currentTable: table,
                          referencedTable: $SourceHeadsReferences
                              ._sourceDependenciesRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $SourceHeadsReferences(
                                db,
                                table,
                                p0,
                              ).sourceDependenciesRefs,
                          currentColumn: 'id',
                          referencedColumn: 'source_id',
                          typedResults: items,
                        ),
                      if (lifecycleEventsRefs)
                        await $_getPrefetchedDataByColumns<
                          SourceHead,
                          SourceHeads,
                          LifecycleEvent,
                          LifecycleEvents
                        >(
                          currentTable: table,
                          referencedTable: $SourceHeadsReferences
                              ._lifecycleEventsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $SourceHeadsReferences(
                                db,
                                table,
                                p0,
                              ).lifecycleEventsRefs,
                          currentColumn: 'id',
                          referencedColumn: 'source_id',
                          typedResults: items,
                        ),
                      if (embeddingVectorsRefs)
                        await $_getPrefetchedDataByColumns<
                          SourceHead,
                          SourceHeads,
                          EmbeddingVector,
                          EmbeddingVectors
                        >(
                          currentTable: table,
                          referencedTable: $SourceHeadsReferences
                              ._embeddingVectorsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $SourceHeadsReferences(
                                db,
                                table,
                                p0,
                              ).embeddingVectorsRefs,
                          currentColumn: 'id',
                          referencedColumn: 'source_id',
                          typedResults: items,
                        ),
                      if (embeddingPlansRefs)
                        await $_getPrefetchedDataByColumns<
                          SourceHead,
                          SourceHeads,
                          EmbeddingPlan,
                          EmbeddingPlans
                        >(
                          currentTable: table,
                          referencedTable: $SourceHeadsReferences
                              ._embeddingPlansRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $SourceHeadsReferences(
                                db,
                                table,
                                p0,
                              ).embeddingPlansRefs,
                          currentColumn: 'id',
                          referencedColumn: 'source_id',
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $SourceHeadsProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      SourceHeads,
      SourceHead,
      $SourceHeadsFilterComposer,
      $SourceHeadsOrderingComposer,
      $SourceHeadsAnnotationComposer,
      $SourceHeadsCreateCompanionBuilder,
      $SourceHeadsUpdateCompanionBuilder,
      (SourceHead, $SourceHeadsReferences),
      SourceHead,
      PrefetchHooks Function({
        bool meetingId,
        bool sourceVersionsRefs,
        bool sourceDependenciesRefs,
        bool lifecycleEventsRefs,
        bool embeddingVectorsRefs,
        bool embeddingPlansRefs,
      })
    >;
typedef $SourceVersionsCreateCompanionBuilder =
    SourceVersionsCompanion Function({
      required String sourceId,
      required int revision,
      required String payload,
      required String payloadHash,
      required String content,
      required int recordedAt,
      required int acceptedAt,
      required int commitSequence,
      Value<int> rowid,
    });
typedef $SourceVersionsUpdateCompanionBuilder =
    SourceVersionsCompanion Function({
      Value<String> sourceId,
      Value<int> revision,
      Value<String> payload,
      Value<String> payloadHash,
      Value<String> content,
      Value<int> recordedAt,
      Value<int> acceptedAt,
      Value<int> commitSequence,
      Value<int> rowid,
    });

final class $SourceVersionsReferences
    extends BaseReferences<_$MemoryDatabase, SourceVersions, SourceVersion> {
  $SourceVersionsReferences(super.$_db, super.$_table, super.$_typedResult);

  static SourceHeads _sourceIdTable(_$MemoryDatabase db) => db.sourceHeads
      .createAlias('source_versions__source_id__source_heads__id');

  $SourceHeadsProcessedTableManager get sourceId {
    final $_column = $_itemColumn<String>('source_id')!;

    final manager = $SourceHeadsTableManager(
      $_db,
      $_db.sourceHeads,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_sourceIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $SourceVersionsFilterComposer
    extends Composer<_$MemoryDatabase, SourceVersions> {
  $SourceVersionsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payloadHash => $composableBuilder(
    column: $table.payloadHash,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get content => $composableBuilder(
    column: $table.content,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get recordedAt => $composableBuilder(
    column: $table.recordedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get acceptedAt => $composableBuilder(
    column: $table.acceptedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get commitSequence => $composableBuilder(
    column: $table.commitSequence,
    builder: (column) => ColumnFilters(column),
  );

  $SourceHeadsFilterComposer get sourceId {
    final $SourceHeadsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceId,
      referencedTable: $db.sourceHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceHeadsFilterComposer(
            $db: $db,
            $table: $db.sourceHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SourceVersionsOrderingComposer
    extends Composer<_$MemoryDatabase, SourceVersions> {
  $SourceVersionsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payloadHash => $composableBuilder(
    column: $table.payloadHash,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get content => $composableBuilder(
    column: $table.content,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get recordedAt => $composableBuilder(
    column: $table.recordedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get acceptedAt => $composableBuilder(
    column: $table.acceptedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get commitSequence => $composableBuilder(
    column: $table.commitSequence,
    builder: (column) => ColumnOrderings(column),
  );

  $SourceHeadsOrderingComposer get sourceId {
    final $SourceHeadsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceId,
      referencedTable: $db.sourceHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceHeadsOrderingComposer(
            $db: $db,
            $table: $db.sourceHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SourceVersionsAnnotationComposer
    extends Composer<_$MemoryDatabase, SourceVersions> {
  $SourceVersionsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);

  GeneratedColumn<String> get payloadHash => $composableBuilder(
    column: $table.payloadHash,
    builder: (column) => column,
  );

  GeneratedColumn<String> get content =>
      $composableBuilder(column: $table.content, builder: (column) => column);

  GeneratedColumn<int> get recordedAt => $composableBuilder(
    column: $table.recordedAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get acceptedAt => $composableBuilder(
    column: $table.acceptedAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get commitSequence => $composableBuilder(
    column: $table.commitSequence,
    builder: (column) => column,
  );

  $SourceHeadsAnnotationComposer get sourceId {
    final $SourceHeadsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceId,
      referencedTable: $db.sourceHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceHeadsAnnotationComposer(
            $db: $db,
            $table: $db.sourceHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SourceVersionsTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          SourceVersions,
          SourceVersion,
          $SourceVersionsFilterComposer,
          $SourceVersionsOrderingComposer,
          $SourceVersionsAnnotationComposer,
          $SourceVersionsCreateCompanionBuilder,
          $SourceVersionsUpdateCompanionBuilder,
          (SourceVersion, $SourceVersionsReferences),
          SourceVersion,
          PrefetchHooks Function({bool sourceId})
        > {
  $SourceVersionsTableManager(_$MemoryDatabase db, SourceVersions table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $SourceVersionsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $SourceVersionsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $SourceVersionsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> sourceId = const Value.absent(),
                Value<int> revision = const Value.absent(),
                Value<String> payload = const Value.absent(),
                Value<String> payloadHash = const Value.absent(),
                Value<String> content = const Value.absent(),
                Value<int> recordedAt = const Value.absent(),
                Value<int> acceptedAt = const Value.absent(),
                Value<int> commitSequence = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SourceVersionsCompanion(
                sourceId: sourceId,
                revision: revision,
                payload: payload,
                payloadHash: payloadHash,
                content: content,
                recordedAt: recordedAt,
                acceptedAt: acceptedAt,
                commitSequence: commitSequence,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String sourceId,
                required int revision,
                required String payload,
                required String payloadHash,
                required String content,
                required int recordedAt,
                required int acceptedAt,
                required int commitSequence,
                Value<int> rowid = const Value.absent(),
              }) => SourceVersionsCompanion.insert(
                sourceId: sourceId,
                revision: revision,
                payload: payload,
                payloadHash: payloadHash,
                content: content,
                recordedAt: recordedAt,
                acceptedAt: acceptedAt,
                commitSequence: commitSequence,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<SourceVersions, SourceVersion>(table),
                  $SourceVersionsReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({sourceId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (sourceId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.sourceId,
                                referencedTable: $SourceVersionsReferences
                                    ._sourceIdTable(db),
                                referencedColumn: $SourceVersionsReferences
                                    ._sourceIdTable(db)
                                    .id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $SourceVersionsProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      SourceVersions,
      SourceVersion,
      $SourceVersionsFilterComposer,
      $SourceVersionsOrderingComposer,
      $SourceVersionsAnnotationComposer,
      $SourceVersionsCreateCompanionBuilder,
      $SourceVersionsUpdateCompanionBuilder,
      (SourceVersion, $SourceVersionsReferences),
      SourceVersion,
      PrefetchHooks Function({bool sourceId})
    >;
typedef $PageHeadsCreateCompanionBuilder =
    PageHeadsCompanion Function({
      required String id,
      required int revision,
      Value<String?> parentId,
      Value<int> rowid,
    });
typedef $PageHeadsUpdateCompanionBuilder =
    PageHeadsCompanion Function({
      Value<String> id,
      Value<int> revision,
      Value<String?> parentId,
      Value<int> rowid,
    });

final class $PageHeadsReferences
    extends BaseReferences<_$MemoryDatabase, PageHeads, PageHead> {
  $PageHeadsReferences(super.$_db, super.$_table, super.$_typedResult);

  static PageHeads _parentIdTable(_$MemoryDatabase db) =>
      db.pageHeads.createAlias('page_heads__parent_id__page_heads__id');

  $PageHeadsProcessedTableManager? get parentId {
    final $_column = $_itemColumn<String>('parent_id');
    if ($_column == null) return null;
    final manager = $PageHeadsTableManager(
      $_db,
      $_db.pageHeads,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_parentIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static MultiTypedResultKey<PageVersions, List<PageVersion>>
  _pageVersionsRefsTable(_$MemoryDatabase db) => MultiTypedResultKey.fromTable(
    db.pageVersions,
    aliasName: 'page_heads__id__page_versions__page_id',
  );

  $PageVersionsProcessedTableManager get pageVersionsRefs {
    final manager = $PageVersionsTableManager(
      $_db,
      $_db.pageVersions,
    ).filter((f) => f.pageId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_pageVersionsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $PageHeadsFilterComposer extends Composer<_$MemoryDatabase, PageHeads> {
  $PageHeadsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnFilters(column),
  );

  $PageHeadsFilterComposer get parentId {
    final $PageHeadsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.parentId,
      referencedTable: $db.pageHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $PageHeadsFilterComposer(
            $db: $db,
            $table: $db.pageHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<bool> pageVersionsRefs(
    Expression<bool> Function($PageVersionsFilterComposer f) f,
  ) {
    final $PageVersionsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.pageVersions,
      getReferencedColumn: (t) => t.pageId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $PageVersionsFilterComposer(
            $db: $db,
            $table: $db.pageVersions,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $PageHeadsOrderingComposer extends Composer<_$MemoryDatabase, PageHeads> {
  $PageHeadsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnOrderings(column),
  );

  $PageHeadsOrderingComposer get parentId {
    final $PageHeadsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.parentId,
      referencedTable: $db.pageHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $PageHeadsOrderingComposer(
            $db: $db,
            $table: $db.pageHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $PageHeadsAnnotationComposer
    extends Composer<_$MemoryDatabase, PageHeads> {
  $PageHeadsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  $PageHeadsAnnotationComposer get parentId {
    final $PageHeadsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.parentId,
      referencedTable: $db.pageHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $PageHeadsAnnotationComposer(
            $db: $db,
            $table: $db.pageHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<T> pageVersionsRefs<T extends Object>(
    Expression<T> Function($PageVersionsAnnotationComposer a) f,
  ) {
    final $PageVersionsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.pageVersions,
      getReferencedColumn: (t) => t.pageId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $PageVersionsAnnotationComposer(
            $db: $db,
            $table: $db.pageVersions,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $PageHeadsTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          PageHeads,
          PageHead,
          $PageHeadsFilterComposer,
          $PageHeadsOrderingComposer,
          $PageHeadsAnnotationComposer,
          $PageHeadsCreateCompanionBuilder,
          $PageHeadsUpdateCompanionBuilder,
          (PageHead, $PageHeadsReferences),
          PageHead,
          PrefetchHooks Function({bool parentId, bool pageVersionsRefs})
        > {
  $PageHeadsTableManager(_$MemoryDatabase db, PageHeads table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $PageHeadsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $PageHeadsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $PageHeadsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<int> revision = const Value.absent(),
                Value<String?> parentId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PageHeadsCompanion(
                id: id,
                revision: revision,
                parentId: parentId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required int revision,
                Value<String?> parentId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PageHeadsCompanion.insert(
                id: id,
                revision: revision,
                parentId: parentId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<PageHeads, PageHead>(table),
                  $PageHeadsReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({parentId = false, pageVersionsRefs = false}) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (pageVersionsRefs) db.pageVersions,
                  ],
                  addJoins:
                      <
                        T extends TableManagerState<
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic
                        >
                      >(state) {
                        if (parentId) {
                          state =
                              state.withJoin(
                                    currentTable: table,
                                    currentColumn: table.parentId,
                                    referencedTable: $PageHeadsReferences
                                        ._parentIdTable(db),
                                    referencedColumn: $PageHeadsReferences
                                        ._parentIdTable(db)
                                        .id,
                                  )
                                  as T;
                        }

                        return state;
                      },
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (pageVersionsRefs)
                        await $_getPrefetchedDataByColumns<
                          PageHead,
                          PageHeads,
                          PageVersion,
                          PageVersions
                        >(
                          currentTable: table,
                          referencedTable: $PageHeadsReferences
                              ._pageVersionsRefsTable(db),
                          managerFromTypedResult: (p0) => $PageHeadsReferences(
                            db,
                            table,
                            p0,
                          ).pageVersionsRefs,
                          currentColumn: 'id',
                          referencedColumn: 'page_id',
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $PageHeadsProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      PageHeads,
      PageHead,
      $PageHeadsFilterComposer,
      $PageHeadsOrderingComposer,
      $PageHeadsAnnotationComposer,
      $PageHeadsCreateCompanionBuilder,
      $PageHeadsUpdateCompanionBuilder,
      (PageHead, $PageHeadsReferences),
      PageHead,
      PrefetchHooks Function({bool parentId, bool pageVersionsRefs})
    >;
typedef $PageVersionsCreateCompanionBuilder =
    PageVersionsCompanion Function({
      required String pageId,
      required int revision,
      Value<String?> payload,
      required String health,
      required int commitSequence,
      Value<int> rowid,
    });
typedef $PageVersionsUpdateCompanionBuilder =
    PageVersionsCompanion Function({
      Value<String> pageId,
      Value<int> revision,
      Value<String?> payload,
      Value<String> health,
      Value<int> commitSequence,
      Value<int> rowid,
    });

final class $PageVersionsReferences
    extends BaseReferences<_$MemoryDatabase, PageVersions, PageVersion> {
  $PageVersionsReferences(super.$_db, super.$_table, super.$_typedResult);

  static PageHeads _pageIdTable(_$MemoryDatabase db) =>
      db.pageHeads.createAlias('page_versions__page_id__page_heads__id');

  $PageHeadsProcessedTableManager get pageId {
    final $_column = $_itemColumn<String>('page_id')!;

    final manager = $PageHeadsTableManager(
      $_db,
      $_db.pageHeads,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_pageIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $PageVersionsFilterComposer
    extends Composer<_$MemoryDatabase, PageVersions> {
  $PageVersionsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get health => $composableBuilder(
    column: $table.health,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get commitSequence => $composableBuilder(
    column: $table.commitSequence,
    builder: (column) => ColumnFilters(column),
  );

  $PageHeadsFilterComposer get pageId {
    final $PageHeadsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.pageId,
      referencedTable: $db.pageHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $PageHeadsFilterComposer(
            $db: $db,
            $table: $db.pageHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $PageVersionsOrderingComposer
    extends Composer<_$MemoryDatabase, PageVersions> {
  $PageVersionsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get health => $composableBuilder(
    column: $table.health,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get commitSequence => $composableBuilder(
    column: $table.commitSequence,
    builder: (column) => ColumnOrderings(column),
  );

  $PageHeadsOrderingComposer get pageId {
    final $PageHeadsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.pageId,
      referencedTable: $db.pageHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $PageHeadsOrderingComposer(
            $db: $db,
            $table: $db.pageHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $PageVersionsAnnotationComposer
    extends Composer<_$MemoryDatabase, PageVersions> {
  $PageVersionsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);

  GeneratedColumn<String> get health =>
      $composableBuilder(column: $table.health, builder: (column) => column);

  GeneratedColumn<int> get commitSequence => $composableBuilder(
    column: $table.commitSequence,
    builder: (column) => column,
  );

  $PageHeadsAnnotationComposer get pageId {
    final $PageHeadsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.pageId,
      referencedTable: $db.pageHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $PageHeadsAnnotationComposer(
            $db: $db,
            $table: $db.pageHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $PageVersionsTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          PageVersions,
          PageVersion,
          $PageVersionsFilterComposer,
          $PageVersionsOrderingComposer,
          $PageVersionsAnnotationComposer,
          $PageVersionsCreateCompanionBuilder,
          $PageVersionsUpdateCompanionBuilder,
          (PageVersion, $PageVersionsReferences),
          PageVersion,
          PrefetchHooks Function({bool pageId})
        > {
  $PageVersionsTableManager(_$MemoryDatabase db, PageVersions table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $PageVersionsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $PageVersionsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $PageVersionsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> pageId = const Value.absent(),
                Value<int> revision = const Value.absent(),
                Value<String?> payload = const Value.absent(),
                Value<String> health = const Value.absent(),
                Value<int> commitSequence = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PageVersionsCompanion(
                pageId: pageId,
                revision: revision,
                payload: payload,
                health: health,
                commitSequence: commitSequence,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String pageId,
                required int revision,
                Value<String?> payload = const Value.absent(),
                required String health,
                required int commitSequence,
                Value<int> rowid = const Value.absent(),
              }) => PageVersionsCompanion.insert(
                pageId: pageId,
                revision: revision,
                payload: payload,
                health: health,
                commitSequence: commitSequence,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<PageVersions, PageVersion>(table),
                  $PageVersionsReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({pageId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (pageId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.pageId,
                                referencedTable: $PageVersionsReferences
                                    ._pageIdTable(db),
                                referencedColumn: $PageVersionsReferences
                                    ._pageIdTable(db)
                                    .id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $PageVersionsProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      PageVersions,
      PageVersion,
      $PageVersionsFilterComposer,
      $PageVersionsOrderingComposer,
      $PageVersionsAnnotationComposer,
      $PageVersionsCreateCompanionBuilder,
      $PageVersionsUpdateCompanionBuilder,
      (PageVersion, $PageVersionsReferences),
      PageVersion,
      PrefetchHooks Function({bool pageId})
    >;
typedef $SourceDependenciesCreateCompanionBuilder =
    SourceDependenciesCompanion Function({
      required String pageId,
      required int pageRevision,
      required String sourceId,
      required int sourceRevision,
      Value<int> rowid,
    });
typedef $SourceDependenciesUpdateCompanionBuilder =
    SourceDependenciesCompanion Function({
      Value<String> pageId,
      Value<int> pageRevision,
      Value<String> sourceId,
      Value<int> sourceRevision,
      Value<int> rowid,
    });

final class $SourceDependenciesReferences
    extends
        BaseReferences<_$MemoryDatabase, SourceDependencies, SourceDependency> {
  $SourceDependenciesReferences(super.$_db, super.$_table, super.$_typedResult);

  static SourceHeads _sourceIdTable(_$MemoryDatabase db) => db.sourceHeads
      .createAlias('source_dependencies__source_id__source_heads__id');

  $SourceHeadsProcessedTableManager get sourceId {
    final $_column = $_itemColumn<String>('source_id')!;

    final manager = $SourceHeadsTableManager(
      $_db,
      $_db.sourceHeads,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_sourceIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $SourceDependenciesFilterComposer
    extends Composer<_$MemoryDatabase, SourceDependencies> {
  $SourceDependenciesFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get pageId => $composableBuilder(
    column: $table.pageId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get pageRevision => $composableBuilder(
    column: $table.pageRevision,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sourceRevision => $composableBuilder(
    column: $table.sourceRevision,
    builder: (column) => ColumnFilters(column),
  );

  $SourceHeadsFilterComposer get sourceId {
    final $SourceHeadsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceId,
      referencedTable: $db.sourceHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceHeadsFilterComposer(
            $db: $db,
            $table: $db.sourceHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SourceDependenciesOrderingComposer
    extends Composer<_$MemoryDatabase, SourceDependencies> {
  $SourceDependenciesOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get pageId => $composableBuilder(
    column: $table.pageId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get pageRevision => $composableBuilder(
    column: $table.pageRevision,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sourceRevision => $composableBuilder(
    column: $table.sourceRevision,
    builder: (column) => ColumnOrderings(column),
  );

  $SourceHeadsOrderingComposer get sourceId {
    final $SourceHeadsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceId,
      referencedTable: $db.sourceHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceHeadsOrderingComposer(
            $db: $db,
            $table: $db.sourceHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SourceDependenciesAnnotationComposer
    extends Composer<_$MemoryDatabase, SourceDependencies> {
  $SourceDependenciesAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get pageId =>
      $composableBuilder(column: $table.pageId, builder: (column) => column);

  GeneratedColumn<int> get pageRevision => $composableBuilder(
    column: $table.pageRevision,
    builder: (column) => column,
  );

  GeneratedColumn<int> get sourceRevision => $composableBuilder(
    column: $table.sourceRevision,
    builder: (column) => column,
  );

  $SourceHeadsAnnotationComposer get sourceId {
    final $SourceHeadsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceId,
      referencedTable: $db.sourceHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceHeadsAnnotationComposer(
            $db: $db,
            $table: $db.sourceHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SourceDependenciesTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          SourceDependencies,
          SourceDependency,
          $SourceDependenciesFilterComposer,
          $SourceDependenciesOrderingComposer,
          $SourceDependenciesAnnotationComposer,
          $SourceDependenciesCreateCompanionBuilder,
          $SourceDependenciesUpdateCompanionBuilder,
          (SourceDependency, $SourceDependenciesReferences),
          SourceDependency,
          PrefetchHooks Function({bool sourceId})
        > {
  $SourceDependenciesTableManager(_$MemoryDatabase db, SourceDependencies table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $SourceDependenciesFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $SourceDependenciesOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $SourceDependenciesAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> pageId = const Value.absent(),
                Value<int> pageRevision = const Value.absent(),
                Value<String> sourceId = const Value.absent(),
                Value<int> sourceRevision = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SourceDependenciesCompanion(
                pageId: pageId,
                pageRevision: pageRevision,
                sourceId: sourceId,
                sourceRevision: sourceRevision,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String pageId,
                required int pageRevision,
                required String sourceId,
                required int sourceRevision,
                Value<int> rowid = const Value.absent(),
              }) => SourceDependenciesCompanion.insert(
                pageId: pageId,
                pageRevision: pageRevision,
                sourceId: sourceId,
                sourceRevision: sourceRevision,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<SourceDependencies, SourceDependency>(table),
                  $SourceDependenciesReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({sourceId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (sourceId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.sourceId,
                                referencedTable: $SourceDependenciesReferences
                                    ._sourceIdTable(db),
                                referencedColumn: $SourceDependenciesReferences
                                    ._sourceIdTable(db)
                                    .id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $SourceDependenciesProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      SourceDependencies,
      SourceDependency,
      $SourceDependenciesFilterComposer,
      $SourceDependenciesOrderingComposer,
      $SourceDependenciesAnnotationComposer,
      $SourceDependenciesCreateCompanionBuilder,
      $SourceDependenciesUpdateCompanionBuilder,
      (SourceDependency, $SourceDependenciesReferences),
      SourceDependency,
      PrefetchHooks Function({bool sourceId})
    >;
typedef $OperationReceiptsCreateCompanionBuilder =
    OperationReceiptsCompanion Function({
      required String operationId,
      required String requestHash,
      required String receipt,
      Value<int> rowid,
    });
typedef $OperationReceiptsUpdateCompanionBuilder =
    OperationReceiptsCompanion Function({
      Value<String> operationId,
      Value<String> requestHash,
      Value<String> receipt,
      Value<int> rowid,
    });

class $OperationReceiptsFilterComposer
    extends Composer<_$MemoryDatabase, OperationReceipts> {
  $OperationReceiptsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get operationId => $composableBuilder(
    column: $table.operationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get requestHash => $composableBuilder(
    column: $table.requestHash,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get receipt => $composableBuilder(
    column: $table.receipt,
    builder: (column) => ColumnFilters(column),
  );
}

class $OperationReceiptsOrderingComposer
    extends Composer<_$MemoryDatabase, OperationReceipts> {
  $OperationReceiptsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get operationId => $composableBuilder(
    column: $table.operationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get requestHash => $composableBuilder(
    column: $table.requestHash,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get receipt => $composableBuilder(
    column: $table.receipt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $OperationReceiptsAnnotationComposer
    extends Composer<_$MemoryDatabase, OperationReceipts> {
  $OperationReceiptsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get operationId => $composableBuilder(
    column: $table.operationId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get requestHash => $composableBuilder(
    column: $table.requestHash,
    builder: (column) => column,
  );

  GeneratedColumn<String> get receipt =>
      $composableBuilder(column: $table.receipt, builder: (column) => column);
}

class $OperationReceiptsTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          OperationReceipts,
          OperationReceipt,
          $OperationReceiptsFilterComposer,
          $OperationReceiptsOrderingComposer,
          $OperationReceiptsAnnotationComposer,
          $OperationReceiptsCreateCompanionBuilder,
          $OperationReceiptsUpdateCompanionBuilder,
          (
            OperationReceipt,
            BaseReferences<
              _$MemoryDatabase,
              OperationReceipts,
              OperationReceipt
            >,
          ),
          OperationReceipt,
          PrefetchHooks Function()
        > {
  $OperationReceiptsTableManager(_$MemoryDatabase db, OperationReceipts table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $OperationReceiptsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $OperationReceiptsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $OperationReceiptsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> operationId = const Value.absent(),
                Value<String> requestHash = const Value.absent(),
                Value<String> receipt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => OperationReceiptsCompanion(
                operationId: operationId,
                requestHash: requestHash,
                receipt: receipt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String operationId,
                required String requestHash,
                required String receipt,
                Value<int> rowid = const Value.absent(),
              }) => OperationReceiptsCompanion.insert(
                operationId: operationId,
                requestHash: requestHash,
                receipt: receipt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<OperationReceipts, OperationReceipt>(table),
                  BaseReferences<
                    _$MemoryDatabase,
                    OperationReceipts,
                    OperationReceipt
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $OperationReceiptsProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      OperationReceipts,
      OperationReceipt,
      $OperationReceiptsFilterComposer,
      $OperationReceiptsOrderingComposer,
      $OperationReceiptsAnnotationComposer,
      $OperationReceiptsCreateCompanionBuilder,
      $OperationReceiptsUpdateCompanionBuilder,
      (
        OperationReceipt,
        BaseReferences<_$MemoryDatabase, OperationReceipts, OperationReceipt>,
      ),
      OperationReceipt,
      PrefetchHooks Function()
    >;
typedef $OutboxJobsCreateCompanionBuilder =
    OutboxJobsCompanion Function({
      required String id,
      required String kind,
      required String targetId,
      required int targetRevision,
      required int commitSequence,
      Value<String> status,
      Value<int> leaseToken,
      Value<int?> leaseUntil,
      Value<int> attempts,
      Value<int> rowid,
    });
typedef $OutboxJobsUpdateCompanionBuilder =
    OutboxJobsCompanion Function({
      Value<String> id,
      Value<String> kind,
      Value<String> targetId,
      Value<int> targetRevision,
      Value<int> commitSequence,
      Value<String> status,
      Value<int> leaseToken,
      Value<int?> leaseUntil,
      Value<int> attempts,
      Value<int> rowid,
    });

final class $OutboxJobsReferences
    extends BaseReferences<_$MemoryDatabase, OutboxJobs, OutboxJob> {
  $OutboxJobsReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<SynthesisState, List<SynthesisStateData>>
  _synthesisStateRefsTable(_$MemoryDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.synthesisState,
        aliasName: 'outbox_jobs__id__synthesis_state__job_id',
      );

  $SynthesisStateProcessedTableManager get synthesisStateRefs {
    final manager = $SynthesisStateTableManager(
      $_db,
      $_db.synthesisState,
    ).filter((f) => f.jobId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_synthesisStateRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<SynthesisProgress, List<SynthesisProgressData>>
  _synthesisProgressRefsTable(_$MemoryDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.synthesisProgress,
        aliasName: 'outbox_jobs__id__synthesis_progress__job_id',
      );

  $SynthesisProgressProcessedTableManager get synthesisProgressRefs {
    final manager = $SynthesisProgressTableManager(
      $_db,
      $_db.synthesisProgress,
    ).filter((f) => f.jobId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(
      _synthesisProgressRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $OutboxJobsFilterComposer extends Composer<_$MemoryDatabase, OutboxJobs> {
  $OutboxJobsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get targetId => $composableBuilder(
    column: $table.targetId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get targetRevision => $composableBuilder(
    column: $table.targetRevision,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get commitSequence => $composableBuilder(
    column: $table.commitSequence,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get leaseToken => $composableBuilder(
    column: $table.leaseToken,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get leaseUntil => $composableBuilder(
    column: $table.leaseUntil,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> synthesisStateRefs(
    Expression<bool> Function($SynthesisStateFilterComposer f) f,
  ) {
    final $SynthesisStateFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.synthesisState,
      getReferencedColumn: (t) => t.jobId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SynthesisStateFilterComposer(
            $db: $db,
            $table: $db.synthesisState,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> synthesisProgressRefs(
    Expression<bool> Function($SynthesisProgressFilterComposer f) f,
  ) {
    final $SynthesisProgressFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.synthesisProgress,
      getReferencedColumn: (t) => t.jobId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SynthesisProgressFilterComposer(
            $db: $db,
            $table: $db.synthesisProgress,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $OutboxJobsOrderingComposer
    extends Composer<_$MemoryDatabase, OutboxJobs> {
  $OutboxJobsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get targetId => $composableBuilder(
    column: $table.targetId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get targetRevision => $composableBuilder(
    column: $table.targetRevision,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get commitSequence => $composableBuilder(
    column: $table.commitSequence,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get leaseToken => $composableBuilder(
    column: $table.leaseToken,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get leaseUntil => $composableBuilder(
    column: $table.leaseUntil,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnOrderings(column),
  );
}

class $OutboxJobsAnnotationComposer
    extends Composer<_$MemoryDatabase, OutboxJobs> {
  $OutboxJobsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get targetId =>
      $composableBuilder(column: $table.targetId, builder: (column) => column);

  GeneratedColumn<int> get targetRevision => $composableBuilder(
    column: $table.targetRevision,
    builder: (column) => column,
  );

  GeneratedColumn<int> get commitSequence => $composableBuilder(
    column: $table.commitSequence,
    builder: (column) => column,
  );

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<int> get leaseToken => $composableBuilder(
    column: $table.leaseToken,
    builder: (column) => column,
  );

  GeneratedColumn<int> get leaseUntil => $composableBuilder(
    column: $table.leaseUntil,
    builder: (column) => column,
  );

  GeneratedColumn<int> get attempts =>
      $composableBuilder(column: $table.attempts, builder: (column) => column);

  Expression<T> synthesisStateRefs<T extends Object>(
    Expression<T> Function($SynthesisStateAnnotationComposer a) f,
  ) {
    final $SynthesisStateAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.synthesisState,
      getReferencedColumn: (t) => t.jobId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SynthesisStateAnnotationComposer(
            $db: $db,
            $table: $db.synthesisState,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> synthesisProgressRefs<T extends Object>(
    Expression<T> Function($SynthesisProgressAnnotationComposer a) f,
  ) {
    final $SynthesisProgressAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.synthesisProgress,
      getReferencedColumn: (t) => t.jobId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SynthesisProgressAnnotationComposer(
            $db: $db,
            $table: $db.synthesisProgress,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $OutboxJobsTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          OutboxJobs,
          OutboxJob,
          $OutboxJobsFilterComposer,
          $OutboxJobsOrderingComposer,
          $OutboxJobsAnnotationComposer,
          $OutboxJobsCreateCompanionBuilder,
          $OutboxJobsUpdateCompanionBuilder,
          (OutboxJob, $OutboxJobsReferences),
          OutboxJob,
          PrefetchHooks Function({
            bool synthesisStateRefs,
            bool synthesisProgressRefs,
          })
        > {
  $OutboxJobsTableManager(_$MemoryDatabase db, OutboxJobs table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $OutboxJobsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $OutboxJobsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $OutboxJobsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<String> targetId = const Value.absent(),
                Value<int> targetRevision = const Value.absent(),
                Value<int> commitSequence = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<int> leaseToken = const Value.absent(),
                Value<int?> leaseUntil = const Value.absent(),
                Value<int> attempts = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => OutboxJobsCompanion(
                id: id,
                kind: kind,
                targetId: targetId,
                targetRevision: targetRevision,
                commitSequence: commitSequence,
                status: status,
                leaseToken: leaseToken,
                leaseUntil: leaseUntil,
                attempts: attempts,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String kind,
                required String targetId,
                required int targetRevision,
                required int commitSequence,
                Value<String> status = const Value.absent(),
                Value<int> leaseToken = const Value.absent(),
                Value<int?> leaseUntil = const Value.absent(),
                Value<int> attempts = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => OutboxJobsCompanion.insert(
                id: id,
                kind: kind,
                targetId: targetId,
                targetRevision: targetRevision,
                commitSequence: commitSequence,
                status: status,
                leaseToken: leaseToken,
                leaseUntil: leaseUntil,
                attempts: attempts,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<OutboxJobs, OutboxJob>(table),
                  $OutboxJobsReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({synthesisStateRefs = false, synthesisProgressRefs = false}) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (synthesisStateRefs) db.synthesisState,
                    if (synthesisProgressRefs) db.synthesisProgress,
                  ],
                  addJoins: null,
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (synthesisStateRefs)
                        await $_getPrefetchedDataByColumns<
                          OutboxJob,
                          OutboxJobs,
                          SynthesisStateData,
                          SynthesisState
                        >(
                          currentTable: table,
                          referencedTable: $OutboxJobsReferences
                              ._synthesisStateRefsTable(db),
                          managerFromTypedResult: (p0) => $OutboxJobsReferences(
                            db,
                            table,
                            p0,
                          ).synthesisStateRefs,
                          currentColumn: 'id',
                          referencedColumn: 'job_id',
                          typedResults: items,
                        ),
                      if (synthesisProgressRefs)
                        await $_getPrefetchedDataByColumns<
                          OutboxJob,
                          OutboxJobs,
                          SynthesisProgressData,
                          SynthesisProgress
                        >(
                          currentTable: table,
                          referencedTable: $OutboxJobsReferences
                              ._synthesisProgressRefsTable(db),
                          managerFromTypedResult: (p0) => $OutboxJobsReferences(
                            db,
                            table,
                            p0,
                          ).synthesisProgressRefs,
                          currentColumn: 'id',
                          referencedColumn: 'job_id',
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $OutboxJobsProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      OutboxJobs,
      OutboxJob,
      $OutboxJobsFilterComposer,
      $OutboxJobsOrderingComposer,
      $OutboxJobsAnnotationComposer,
      $OutboxJobsCreateCompanionBuilder,
      $OutboxJobsUpdateCompanionBuilder,
      (OutboxJob, $OutboxJobsReferences),
      OutboxJob,
      PrefetchHooks Function({
        bool synthesisStateRefs,
        bool synthesisProgressRefs,
      })
    >;
typedef $LifecycleEventsCreateCompanionBuilder =
    LifecycleEventsCompanion Function({
      required String operationId,
      required String sourceId,
      required int generation,
      required String state,
      required int commitSequence,
      Value<int> rowid,
    });
typedef $LifecycleEventsUpdateCompanionBuilder =
    LifecycleEventsCompanion Function({
      Value<String> operationId,
      Value<String> sourceId,
      Value<int> generation,
      Value<String> state,
      Value<int> commitSequence,
      Value<int> rowid,
    });

final class $LifecycleEventsReferences
    extends BaseReferences<_$MemoryDatabase, LifecycleEvents, LifecycleEvent> {
  $LifecycleEventsReferences(super.$_db, super.$_table, super.$_typedResult);

  static SourceHeads _sourceIdTable(_$MemoryDatabase db) => db.sourceHeads
      .createAlias('lifecycle_events__source_id__source_heads__id');

  $SourceHeadsProcessedTableManager get sourceId {
    final $_column = $_itemColumn<String>('source_id')!;

    final manager = $SourceHeadsTableManager(
      $_db,
      $_db.sourceHeads,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_sourceIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $LifecycleEventsFilterComposer
    extends Composer<_$MemoryDatabase, LifecycleEvents> {
  $LifecycleEventsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get operationId => $composableBuilder(
    column: $table.operationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get generation => $composableBuilder(
    column: $table.generation,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get commitSequence => $composableBuilder(
    column: $table.commitSequence,
    builder: (column) => ColumnFilters(column),
  );

  $SourceHeadsFilterComposer get sourceId {
    final $SourceHeadsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceId,
      referencedTable: $db.sourceHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceHeadsFilterComposer(
            $db: $db,
            $table: $db.sourceHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $LifecycleEventsOrderingComposer
    extends Composer<_$MemoryDatabase, LifecycleEvents> {
  $LifecycleEventsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get operationId => $composableBuilder(
    column: $table.operationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get generation => $composableBuilder(
    column: $table.generation,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get commitSequence => $composableBuilder(
    column: $table.commitSequence,
    builder: (column) => ColumnOrderings(column),
  );

  $SourceHeadsOrderingComposer get sourceId {
    final $SourceHeadsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceId,
      referencedTable: $db.sourceHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceHeadsOrderingComposer(
            $db: $db,
            $table: $db.sourceHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $LifecycleEventsAnnotationComposer
    extends Composer<_$MemoryDatabase, LifecycleEvents> {
  $LifecycleEventsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get operationId => $composableBuilder(
    column: $table.operationId,
    builder: (column) => column,
  );

  GeneratedColumn<int> get generation => $composableBuilder(
    column: $table.generation,
    builder: (column) => column,
  );

  GeneratedColumn<String> get state =>
      $composableBuilder(column: $table.state, builder: (column) => column);

  GeneratedColumn<int> get commitSequence => $composableBuilder(
    column: $table.commitSequence,
    builder: (column) => column,
  );

  $SourceHeadsAnnotationComposer get sourceId {
    final $SourceHeadsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceId,
      referencedTable: $db.sourceHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceHeadsAnnotationComposer(
            $db: $db,
            $table: $db.sourceHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $LifecycleEventsTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          LifecycleEvents,
          LifecycleEvent,
          $LifecycleEventsFilterComposer,
          $LifecycleEventsOrderingComposer,
          $LifecycleEventsAnnotationComposer,
          $LifecycleEventsCreateCompanionBuilder,
          $LifecycleEventsUpdateCompanionBuilder,
          (LifecycleEvent, $LifecycleEventsReferences),
          LifecycleEvent,
          PrefetchHooks Function({bool sourceId})
        > {
  $LifecycleEventsTableManager(_$MemoryDatabase db, LifecycleEvents table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $LifecycleEventsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $LifecycleEventsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $LifecycleEventsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> operationId = const Value.absent(),
                Value<String> sourceId = const Value.absent(),
                Value<int> generation = const Value.absent(),
                Value<String> state = const Value.absent(),
                Value<int> commitSequence = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LifecycleEventsCompanion(
                operationId: operationId,
                sourceId: sourceId,
                generation: generation,
                state: state,
                commitSequence: commitSequence,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String operationId,
                required String sourceId,
                required int generation,
                required String state,
                required int commitSequence,
                Value<int> rowid = const Value.absent(),
              }) => LifecycleEventsCompanion.insert(
                operationId: operationId,
                sourceId: sourceId,
                generation: generation,
                state: state,
                commitSequence: commitSequence,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<LifecycleEvents, LifecycleEvent>(table),
                  $LifecycleEventsReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({sourceId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (sourceId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.sourceId,
                                referencedTable: $LifecycleEventsReferences
                                    ._sourceIdTable(db),
                                referencedColumn: $LifecycleEventsReferences
                                    ._sourceIdTable(db)
                                    .id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $LifecycleEventsProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      LifecycleEvents,
      LifecycleEvent,
      $LifecycleEventsFilterComposer,
      $LifecycleEventsOrderingComposer,
      $LifecycleEventsAnnotationComposer,
      $LifecycleEventsCreateCompanionBuilder,
      $LifecycleEventsUpdateCompanionBuilder,
      (LifecycleEvent, $LifecycleEventsReferences),
      LifecycleEvent,
      PrefetchHooks Function({bool sourceId})
    >;
typedef $EmbeddingProfilesCreateCompanionBuilder =
    EmbeddingProfilesCompanion Function({
      required String id,
      required String payload,
      Value<int> rowid,
    });
typedef $EmbeddingProfilesUpdateCompanionBuilder =
    EmbeddingProfilesCompanion Function({
      Value<String> id,
      Value<String> payload,
      Value<int> rowid,
    });

final class $EmbeddingProfilesReferences
    extends
        BaseReferences<_$MemoryDatabase, EmbeddingProfiles, EmbeddingProfile> {
  $EmbeddingProfilesReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<EmbeddingGenerations, List<EmbeddingGeneration>>
  _embeddingGenerationsRefsTable(_$MemoryDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.embeddingGenerations,
        aliasName: 'embedding_profiles__id__embedding_generations__profile_id',
      );

  $EmbeddingGenerationsProcessedTableManager get embeddingGenerationsRefs {
    final manager = $EmbeddingGenerationsTableManager(
      $_db,
      $_db.embeddingGenerations,
    ).filter((f) => f.profileId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(
      _embeddingGenerationsRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $EmbeddingProfilesFilterComposer
    extends Composer<_$MemoryDatabase, EmbeddingProfiles> {
  $EmbeddingProfilesFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> embeddingGenerationsRefs(
    Expression<bool> Function($EmbeddingGenerationsFilterComposer f) f,
  ) {
    final $EmbeddingGenerationsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.embeddingGenerations,
      getReferencedColumn: (t) => t.profileId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingGenerationsFilterComposer(
            $db: $db,
            $table: $db.embeddingGenerations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $EmbeddingProfilesOrderingComposer
    extends Composer<_$MemoryDatabase, EmbeddingProfiles> {
  $EmbeddingProfilesOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get payload => $composableBuilder(
    column: $table.payload,
    builder: (column) => ColumnOrderings(column),
  );
}

class $EmbeddingProfilesAnnotationComposer
    extends Composer<_$MemoryDatabase, EmbeddingProfiles> {
  $EmbeddingProfilesAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => column);

  Expression<T> embeddingGenerationsRefs<T extends Object>(
    Expression<T> Function($EmbeddingGenerationsAnnotationComposer a) f,
  ) {
    final $EmbeddingGenerationsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.embeddingGenerations,
      getReferencedColumn: (t) => t.profileId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingGenerationsAnnotationComposer(
            $db: $db,
            $table: $db.embeddingGenerations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $EmbeddingProfilesTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          EmbeddingProfiles,
          EmbeddingProfile,
          $EmbeddingProfilesFilterComposer,
          $EmbeddingProfilesOrderingComposer,
          $EmbeddingProfilesAnnotationComposer,
          $EmbeddingProfilesCreateCompanionBuilder,
          $EmbeddingProfilesUpdateCompanionBuilder,
          (EmbeddingProfile, $EmbeddingProfilesReferences),
          EmbeddingProfile,
          PrefetchHooks Function({bool embeddingGenerationsRefs})
        > {
  $EmbeddingProfilesTableManager(_$MemoryDatabase db, EmbeddingProfiles table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $EmbeddingProfilesFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $EmbeddingProfilesOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $EmbeddingProfilesAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> payload = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => EmbeddingProfilesCompanion(
                id: id,
                payload: payload,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String payload,
                Value<int> rowid = const Value.absent(),
              }) => EmbeddingProfilesCompanion.insert(
                id: id,
                payload: payload,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<EmbeddingProfiles, EmbeddingProfile>(table),
                  $EmbeddingProfilesReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({embeddingGenerationsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [
                if (embeddingGenerationsRefs) db.embeddingGenerations,
              ],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (embeddingGenerationsRefs)
                    await $_getPrefetchedDataByColumns<
                      EmbeddingProfile,
                      EmbeddingProfiles,
                      EmbeddingGeneration,
                      EmbeddingGenerations
                    >(
                      currentTable: table,
                      referencedTable: $EmbeddingProfilesReferences
                          ._embeddingGenerationsRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $EmbeddingProfilesReferences(
                            db,
                            table,
                            p0,
                          ).embeddingGenerationsRefs,
                      currentColumn: 'id',
                      referencedColumn: 'profile_id',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $EmbeddingProfilesProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      EmbeddingProfiles,
      EmbeddingProfile,
      $EmbeddingProfilesFilterComposer,
      $EmbeddingProfilesOrderingComposer,
      $EmbeddingProfilesAnnotationComposer,
      $EmbeddingProfilesCreateCompanionBuilder,
      $EmbeddingProfilesUpdateCompanionBuilder,
      (EmbeddingProfile, $EmbeddingProfilesReferences),
      EmbeddingProfile,
      PrefetchHooks Function({bool embeddingGenerationsRefs})
    >;
typedef $EmbeddingGenerationsCreateCompanionBuilder =
    EmbeddingGenerationsCompanion Function({
      required String id,
      required String profileId,
      required int frontier,
      required String state,
      Value<int> rowid,
    });
typedef $EmbeddingGenerationsUpdateCompanionBuilder =
    EmbeddingGenerationsCompanion Function({
      Value<String> id,
      Value<String> profileId,
      Value<int> frontier,
      Value<String> state,
      Value<int> rowid,
    });

final class $EmbeddingGenerationsReferences
    extends
        BaseReferences<
          _$MemoryDatabase,
          EmbeddingGenerations,
          EmbeddingGeneration
        > {
  $EmbeddingGenerationsReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static EmbeddingProfiles _profileIdTable(_$MemoryDatabase db) => db
      .embeddingProfiles
      .createAlias('embedding_generations__profile_id__embedding_profiles__id');

  $EmbeddingProfilesProcessedTableManager get profileId {
    final $_column = $_itemColumn<String>('profile_id')!;

    final manager = $EmbeddingProfilesTableManager(
      $_db,
      $_db.embeddingProfiles,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_profileIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static MultiTypedResultKey<EmbeddingVectors, List<EmbeddingVector>>
  _embeddingVectorsRefsTable(_$MemoryDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.embeddingVectors,
        aliasName:
            'embedding_generations__id__embedding_vectors__generation_id',
      );

  $EmbeddingVectorsProcessedTableManager get embeddingVectorsRefs {
    final manager = $EmbeddingVectorsTableManager(
      $_db,
      $_db.embeddingVectors,
    ).filter((f) => f.generationId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(
      _embeddingVectorsRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<EmbeddingActive, List<EmbeddingActiveData>>
  _embeddingActiveRefsTable(_$MemoryDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.embeddingActive,
        aliasName: 'embedding_generations__id__embedding_active__generation_id',
      );

  $EmbeddingActiveProcessedTableManager get embeddingActiveRefs {
    final manager = $EmbeddingActiveTableManager(
      $_db,
      $_db.embeddingActive,
    ).filter((f) => f.generationId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(
      _embeddingActiveRefsTable($_db),
    );
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<EmbeddingPlans, List<EmbeddingPlan>>
  _embeddingPlansRefsTable(_$MemoryDatabase db) =>
      MultiTypedResultKey.fromTable(
        db.embeddingPlans,
        aliasName: 'embedding_generations__id__embedding_plans__generation_id',
      );

  $EmbeddingPlansProcessedTableManager get embeddingPlansRefs {
    final manager = $EmbeddingPlansTableManager(
      $_db,
      $_db.embeddingPlans,
    ).filter((f) => f.generationId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_embeddingPlansRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $EmbeddingGenerationsFilterComposer
    extends Composer<_$MemoryDatabase, EmbeddingGenerations> {
  $EmbeddingGenerationsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get frontier => $composableBuilder(
    column: $table.frontier,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnFilters(column),
  );

  $EmbeddingProfilesFilterComposer get profileId {
    final $EmbeddingProfilesFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.profileId,
      referencedTable: $db.embeddingProfiles,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingProfilesFilterComposer(
            $db: $db,
            $table: $db.embeddingProfiles,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<bool> embeddingVectorsRefs(
    Expression<bool> Function($EmbeddingVectorsFilterComposer f) f,
  ) {
    final $EmbeddingVectorsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.embeddingVectors,
      getReferencedColumn: (t) => t.generationId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingVectorsFilterComposer(
            $db: $db,
            $table: $db.embeddingVectors,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> embeddingActiveRefs(
    Expression<bool> Function($EmbeddingActiveFilterComposer f) f,
  ) {
    final $EmbeddingActiveFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.embeddingActive,
      getReferencedColumn: (t) => t.generationId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingActiveFilterComposer(
            $db: $db,
            $table: $db.embeddingActive,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> embeddingPlansRefs(
    Expression<bool> Function($EmbeddingPlansFilterComposer f) f,
  ) {
    final $EmbeddingPlansFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.embeddingPlans,
      getReferencedColumn: (t) => t.generationId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingPlansFilterComposer(
            $db: $db,
            $table: $db.embeddingPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $EmbeddingGenerationsOrderingComposer
    extends Composer<_$MemoryDatabase, EmbeddingGenerations> {
  $EmbeddingGenerationsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get frontier => $composableBuilder(
    column: $table.frontier,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnOrderings(column),
  );

  $EmbeddingProfilesOrderingComposer get profileId {
    final $EmbeddingProfilesOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.profileId,
      referencedTable: $db.embeddingProfiles,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingProfilesOrderingComposer(
            $db: $db,
            $table: $db.embeddingProfiles,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $EmbeddingGenerationsAnnotationComposer
    extends Composer<_$MemoryDatabase, EmbeddingGenerations> {
  $EmbeddingGenerationsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get frontier =>
      $composableBuilder(column: $table.frontier, builder: (column) => column);

  GeneratedColumn<String> get state =>
      $composableBuilder(column: $table.state, builder: (column) => column);

  $EmbeddingProfilesAnnotationComposer get profileId {
    final $EmbeddingProfilesAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.profileId,
      referencedTable: $db.embeddingProfiles,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingProfilesAnnotationComposer(
            $db: $db,
            $table: $db.embeddingProfiles,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<T> embeddingVectorsRefs<T extends Object>(
    Expression<T> Function($EmbeddingVectorsAnnotationComposer a) f,
  ) {
    final $EmbeddingVectorsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.embeddingVectors,
      getReferencedColumn: (t) => t.generationId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingVectorsAnnotationComposer(
            $db: $db,
            $table: $db.embeddingVectors,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> embeddingActiveRefs<T extends Object>(
    Expression<T> Function($EmbeddingActiveAnnotationComposer a) f,
  ) {
    final $EmbeddingActiveAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.embeddingActive,
      getReferencedColumn: (t) => t.generationId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingActiveAnnotationComposer(
            $db: $db,
            $table: $db.embeddingActive,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> embeddingPlansRefs<T extends Object>(
    Expression<T> Function($EmbeddingPlansAnnotationComposer a) f,
  ) {
    final $EmbeddingPlansAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.embeddingPlans,
      getReferencedColumn: (t) => t.generationId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingPlansAnnotationComposer(
            $db: $db,
            $table: $db.embeddingPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $EmbeddingGenerationsTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          EmbeddingGenerations,
          EmbeddingGeneration,
          $EmbeddingGenerationsFilterComposer,
          $EmbeddingGenerationsOrderingComposer,
          $EmbeddingGenerationsAnnotationComposer,
          $EmbeddingGenerationsCreateCompanionBuilder,
          $EmbeddingGenerationsUpdateCompanionBuilder,
          (EmbeddingGeneration, $EmbeddingGenerationsReferences),
          EmbeddingGeneration,
          PrefetchHooks Function({
            bool profileId,
            bool embeddingVectorsRefs,
            bool embeddingActiveRefs,
            bool embeddingPlansRefs,
          })
        > {
  $EmbeddingGenerationsTableManager(
    _$MemoryDatabase db,
    EmbeddingGenerations table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $EmbeddingGenerationsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $EmbeddingGenerationsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $EmbeddingGenerationsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> profileId = const Value.absent(),
                Value<int> frontier = const Value.absent(),
                Value<String> state = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => EmbeddingGenerationsCompanion(
                id: id,
                profileId: profileId,
                frontier: frontier,
                state: state,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String profileId,
                required int frontier,
                required String state,
                Value<int> rowid = const Value.absent(),
              }) => EmbeddingGenerationsCompanion.insert(
                id: id,
                profileId: profileId,
                frontier: frontier,
                state: state,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<EmbeddingGenerations, EmbeddingGeneration>(table),
                  $EmbeddingGenerationsReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({
                profileId = false,
                embeddingVectorsRefs = false,
                embeddingActiveRefs = false,
                embeddingPlansRefs = false,
              }) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (embeddingVectorsRefs) db.embeddingVectors,
                    if (embeddingActiveRefs) db.embeddingActive,
                    if (embeddingPlansRefs) db.embeddingPlans,
                  ],
                  addJoins:
                      <
                        T extends TableManagerState<
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic
                        >
                      >(state) {
                        if (profileId) {
                          state =
                              state.withJoin(
                                    currentTable: table,
                                    currentColumn: table.profileId,
                                    referencedTable:
                                        $EmbeddingGenerationsReferences
                                            ._profileIdTable(db),
                                    referencedColumn:
                                        $EmbeddingGenerationsReferences
                                            ._profileIdTable(db)
                                            .id,
                                  )
                                  as T;
                        }

                        return state;
                      },
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (embeddingVectorsRefs)
                        await $_getPrefetchedDataByColumns<
                          EmbeddingGeneration,
                          EmbeddingGenerations,
                          EmbeddingVector,
                          EmbeddingVectors
                        >(
                          currentTable: table,
                          referencedTable: $EmbeddingGenerationsReferences
                              ._embeddingVectorsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $EmbeddingGenerationsReferences(
                                db,
                                table,
                                p0,
                              ).embeddingVectorsRefs,
                          currentColumn: 'id',
                          referencedColumn: 'generation_id',
                          typedResults: items,
                        ),
                      if (embeddingActiveRefs)
                        await $_getPrefetchedDataByColumns<
                          EmbeddingGeneration,
                          EmbeddingGenerations,
                          EmbeddingActiveData,
                          EmbeddingActive
                        >(
                          currentTable: table,
                          referencedTable: $EmbeddingGenerationsReferences
                              ._embeddingActiveRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $EmbeddingGenerationsReferences(
                                db,
                                table,
                                p0,
                              ).embeddingActiveRefs,
                          currentColumn: 'id',
                          referencedColumn: 'generation_id',
                          typedResults: items,
                        ),
                      if (embeddingPlansRefs)
                        await $_getPrefetchedDataByColumns<
                          EmbeddingGeneration,
                          EmbeddingGenerations,
                          EmbeddingPlan,
                          EmbeddingPlans
                        >(
                          currentTable: table,
                          referencedTable: $EmbeddingGenerationsReferences
                              ._embeddingPlansRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $EmbeddingGenerationsReferences(
                                db,
                                table,
                                p0,
                              ).embeddingPlansRefs,
                          currentColumn: 'id',
                          referencedColumn: 'generation_id',
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $EmbeddingGenerationsProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      EmbeddingGenerations,
      EmbeddingGeneration,
      $EmbeddingGenerationsFilterComposer,
      $EmbeddingGenerationsOrderingComposer,
      $EmbeddingGenerationsAnnotationComposer,
      $EmbeddingGenerationsCreateCompanionBuilder,
      $EmbeddingGenerationsUpdateCompanionBuilder,
      (EmbeddingGeneration, $EmbeddingGenerationsReferences),
      EmbeddingGeneration,
      PrefetchHooks Function({
        bool profileId,
        bool embeddingVectorsRefs,
        bool embeddingActiveRefs,
        bool embeddingPlansRefs,
      })
    >;
typedef $EmbeddingVectorsCreateCompanionBuilder =
    EmbeddingVectorsCompanion Function({
      required String generationId,
      required String sourceId,
      required int sourceRevision,
      required String inputHash,
      required String vector,
      Value<int> rowid,
    });
typedef $EmbeddingVectorsUpdateCompanionBuilder =
    EmbeddingVectorsCompanion Function({
      Value<String> generationId,
      Value<String> sourceId,
      Value<int> sourceRevision,
      Value<String> inputHash,
      Value<String> vector,
      Value<int> rowid,
    });

final class $EmbeddingVectorsReferences
    extends
        BaseReferences<_$MemoryDatabase, EmbeddingVectors, EmbeddingVector> {
  $EmbeddingVectorsReferences(super.$_db, super.$_table, super.$_typedResult);

  static EmbeddingGenerations _generationIdTable(_$MemoryDatabase db) =>
      db.embeddingGenerations.createAlias(
        'embedding_vectors__generation_id__embedding_generations__id',
      );

  $EmbeddingGenerationsProcessedTableManager get generationId {
    final $_column = $_itemColumn<String>('generation_id')!;

    final manager = $EmbeddingGenerationsTableManager(
      $_db,
      $_db.embeddingGenerations,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_generationIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static SourceHeads _sourceIdTable(_$MemoryDatabase db) => db.sourceHeads
      .createAlias('embedding_vectors__source_id__source_heads__id');

  $SourceHeadsProcessedTableManager get sourceId {
    final $_column = $_itemColumn<String>('source_id')!;

    final manager = $SourceHeadsTableManager(
      $_db,
      $_db.sourceHeads,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_sourceIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $EmbeddingVectorsFilterComposer
    extends Composer<_$MemoryDatabase, EmbeddingVectors> {
  $EmbeddingVectorsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get sourceRevision => $composableBuilder(
    column: $table.sourceRevision,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get inputHash => $composableBuilder(
    column: $table.inputHash,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get vector => $composableBuilder(
    column: $table.vector,
    builder: (column) => ColumnFilters(column),
  );

  $EmbeddingGenerationsFilterComposer get generationId {
    final $EmbeddingGenerationsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.generationId,
      referencedTable: $db.embeddingGenerations,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingGenerationsFilterComposer(
            $db: $db,
            $table: $db.embeddingGenerations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $SourceHeadsFilterComposer get sourceId {
    final $SourceHeadsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceId,
      referencedTable: $db.sourceHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceHeadsFilterComposer(
            $db: $db,
            $table: $db.sourceHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $EmbeddingVectorsOrderingComposer
    extends Composer<_$MemoryDatabase, EmbeddingVectors> {
  $EmbeddingVectorsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get sourceRevision => $composableBuilder(
    column: $table.sourceRevision,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get inputHash => $composableBuilder(
    column: $table.inputHash,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get vector => $composableBuilder(
    column: $table.vector,
    builder: (column) => ColumnOrderings(column),
  );

  $EmbeddingGenerationsOrderingComposer get generationId {
    final $EmbeddingGenerationsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.generationId,
      referencedTable: $db.embeddingGenerations,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingGenerationsOrderingComposer(
            $db: $db,
            $table: $db.embeddingGenerations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $SourceHeadsOrderingComposer get sourceId {
    final $SourceHeadsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceId,
      referencedTable: $db.sourceHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceHeadsOrderingComposer(
            $db: $db,
            $table: $db.sourceHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $EmbeddingVectorsAnnotationComposer
    extends Composer<_$MemoryDatabase, EmbeddingVectors> {
  $EmbeddingVectorsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get sourceRevision => $composableBuilder(
    column: $table.sourceRevision,
    builder: (column) => column,
  );

  GeneratedColumn<String> get inputHash =>
      $composableBuilder(column: $table.inputHash, builder: (column) => column);

  GeneratedColumn<String> get vector =>
      $composableBuilder(column: $table.vector, builder: (column) => column);

  $EmbeddingGenerationsAnnotationComposer get generationId {
    final $EmbeddingGenerationsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.generationId,
      referencedTable: $db.embeddingGenerations,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingGenerationsAnnotationComposer(
            $db: $db,
            $table: $db.embeddingGenerations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $SourceHeadsAnnotationComposer get sourceId {
    final $SourceHeadsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceId,
      referencedTable: $db.sourceHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceHeadsAnnotationComposer(
            $db: $db,
            $table: $db.sourceHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $EmbeddingVectorsTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          EmbeddingVectors,
          EmbeddingVector,
          $EmbeddingVectorsFilterComposer,
          $EmbeddingVectorsOrderingComposer,
          $EmbeddingVectorsAnnotationComposer,
          $EmbeddingVectorsCreateCompanionBuilder,
          $EmbeddingVectorsUpdateCompanionBuilder,
          (EmbeddingVector, $EmbeddingVectorsReferences),
          EmbeddingVector,
          PrefetchHooks Function({bool generationId, bool sourceId})
        > {
  $EmbeddingVectorsTableManager(_$MemoryDatabase db, EmbeddingVectors table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $EmbeddingVectorsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $EmbeddingVectorsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $EmbeddingVectorsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> generationId = const Value.absent(),
                Value<String> sourceId = const Value.absent(),
                Value<int> sourceRevision = const Value.absent(),
                Value<String> inputHash = const Value.absent(),
                Value<String> vector = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => EmbeddingVectorsCompanion(
                generationId: generationId,
                sourceId: sourceId,
                sourceRevision: sourceRevision,
                inputHash: inputHash,
                vector: vector,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String generationId,
                required String sourceId,
                required int sourceRevision,
                required String inputHash,
                required String vector,
                Value<int> rowid = const Value.absent(),
              }) => EmbeddingVectorsCompanion.insert(
                generationId: generationId,
                sourceId: sourceId,
                sourceRevision: sourceRevision,
                inputHash: inputHash,
                vector: vector,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<EmbeddingVectors, EmbeddingVector>(table),
                  $EmbeddingVectorsReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({generationId = false, sourceId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (generationId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.generationId,
                                referencedTable: $EmbeddingVectorsReferences
                                    ._generationIdTable(db),
                                referencedColumn: $EmbeddingVectorsReferences
                                    ._generationIdTable(db)
                                    .id,
                              )
                              as T;
                    }
                    if (sourceId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.sourceId,
                                referencedTable: $EmbeddingVectorsReferences
                                    ._sourceIdTable(db),
                                referencedColumn: $EmbeddingVectorsReferences
                                    ._sourceIdTable(db)
                                    .id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $EmbeddingVectorsProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      EmbeddingVectors,
      EmbeddingVector,
      $EmbeddingVectorsFilterComposer,
      $EmbeddingVectorsOrderingComposer,
      $EmbeddingVectorsAnnotationComposer,
      $EmbeddingVectorsCreateCompanionBuilder,
      $EmbeddingVectorsUpdateCompanionBuilder,
      (EmbeddingVector, $EmbeddingVectorsReferences),
      EmbeddingVector,
      PrefetchHooks Function({bool generationId, bool sourceId})
    >;
typedef $EmbeddingActiveCreateCompanionBuilder =
    EmbeddingActiveCompanion Function({
      Value<int> id,
      required String generationId,
    });
typedef $EmbeddingActiveUpdateCompanionBuilder =
    EmbeddingActiveCompanion Function({
      Value<int> id,
      Value<String> generationId,
    });

final class $EmbeddingActiveReferences
    extends
        BaseReferences<_$MemoryDatabase, EmbeddingActive, EmbeddingActiveData> {
  $EmbeddingActiveReferences(super.$_db, super.$_table, super.$_typedResult);

  static EmbeddingGenerations _generationIdTable(_$MemoryDatabase db) =>
      db.embeddingGenerations.createAlias(
        'embedding_active__generation_id__embedding_generations__id',
      );

  $EmbeddingGenerationsProcessedTableManager get generationId {
    final $_column = $_itemColumn<String>('generation_id')!;

    final manager = $EmbeddingGenerationsTableManager(
      $_db,
      $_db.embeddingGenerations,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_generationIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $EmbeddingActiveFilterComposer
    extends Composer<_$MemoryDatabase, EmbeddingActive> {
  $EmbeddingActiveFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  $EmbeddingGenerationsFilterComposer get generationId {
    final $EmbeddingGenerationsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.generationId,
      referencedTable: $db.embeddingGenerations,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingGenerationsFilterComposer(
            $db: $db,
            $table: $db.embeddingGenerations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $EmbeddingActiveOrderingComposer
    extends Composer<_$MemoryDatabase, EmbeddingActive> {
  $EmbeddingActiveOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  $EmbeddingGenerationsOrderingComposer get generationId {
    final $EmbeddingGenerationsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.generationId,
      referencedTable: $db.embeddingGenerations,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingGenerationsOrderingComposer(
            $db: $db,
            $table: $db.embeddingGenerations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $EmbeddingActiveAnnotationComposer
    extends Composer<_$MemoryDatabase, EmbeddingActive> {
  $EmbeddingActiveAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  $EmbeddingGenerationsAnnotationComposer get generationId {
    final $EmbeddingGenerationsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.generationId,
      referencedTable: $db.embeddingGenerations,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingGenerationsAnnotationComposer(
            $db: $db,
            $table: $db.embeddingGenerations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $EmbeddingActiveTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          EmbeddingActive,
          EmbeddingActiveData,
          $EmbeddingActiveFilterComposer,
          $EmbeddingActiveOrderingComposer,
          $EmbeddingActiveAnnotationComposer,
          $EmbeddingActiveCreateCompanionBuilder,
          $EmbeddingActiveUpdateCompanionBuilder,
          (EmbeddingActiveData, $EmbeddingActiveReferences),
          EmbeddingActiveData,
          PrefetchHooks Function({bool generationId})
        > {
  $EmbeddingActiveTableManager(_$MemoryDatabase db, EmbeddingActive table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $EmbeddingActiveFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $EmbeddingActiveOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $EmbeddingActiveAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> generationId = const Value.absent(),
              }) =>
                  EmbeddingActiveCompanion(id: id, generationId: generationId),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String generationId,
              }) => EmbeddingActiveCompanion.insert(
                id: id,
                generationId: generationId,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<EmbeddingActive, EmbeddingActiveData>(table),
                  $EmbeddingActiveReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({generationId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (generationId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.generationId,
                                referencedTable: $EmbeddingActiveReferences
                                    ._generationIdTable(db),
                                referencedColumn: $EmbeddingActiveReferences
                                    ._generationIdTable(db)
                                    .id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $EmbeddingActiveProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      EmbeddingActive,
      EmbeddingActiveData,
      $EmbeddingActiveFilterComposer,
      $EmbeddingActiveOrderingComposer,
      $EmbeddingActiveAnnotationComposer,
      $EmbeddingActiveCreateCompanionBuilder,
      $EmbeddingActiveUpdateCompanionBuilder,
      (EmbeddingActiveData, $EmbeddingActiveReferences),
      EmbeddingActiveData,
      PrefetchHooks Function({bool generationId})
    >;
typedef $SynthesisStateCreateCompanionBuilder =
    SynthesisStateCompanion Function({
      required String jobId,
      required String outcome,
      Value<String?> reason,
      Value<String?> manifest,
      Value<String?> receipt,
      Value<int> rowid,
    });
typedef $SynthesisStateUpdateCompanionBuilder =
    SynthesisStateCompanion Function({
      Value<String> jobId,
      Value<String> outcome,
      Value<String?> reason,
      Value<String?> manifest,
      Value<String?> receipt,
      Value<int> rowid,
    });

final class $SynthesisStateReferences
    extends
        BaseReferences<_$MemoryDatabase, SynthesisState, SynthesisStateData> {
  $SynthesisStateReferences(super.$_db, super.$_table, super.$_typedResult);

  static OutboxJobs _jobIdTable(_$MemoryDatabase db) =>
      db.outboxJobs.createAlias('synthesis_state__job_id__outbox_jobs__id');

  $OutboxJobsProcessedTableManager get jobId {
    final $_column = $_itemColumn<String>('job_id')!;

    final manager = $OutboxJobsTableManager(
      $_db,
      $_db.outboxJobs,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_jobIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $SynthesisStateFilterComposer
    extends Composer<_$MemoryDatabase, SynthesisState> {
  $SynthesisStateFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get outcome => $composableBuilder(
    column: $table.outcome,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get reason => $composableBuilder(
    column: $table.reason,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get manifest => $composableBuilder(
    column: $table.manifest,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get receipt => $composableBuilder(
    column: $table.receipt,
    builder: (column) => ColumnFilters(column),
  );

  $OutboxJobsFilterComposer get jobId {
    final $OutboxJobsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.jobId,
      referencedTable: $db.outboxJobs,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $OutboxJobsFilterComposer(
            $db: $db,
            $table: $db.outboxJobs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SynthesisStateOrderingComposer
    extends Composer<_$MemoryDatabase, SynthesisState> {
  $SynthesisStateOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get outcome => $composableBuilder(
    column: $table.outcome,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get reason => $composableBuilder(
    column: $table.reason,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get manifest => $composableBuilder(
    column: $table.manifest,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get receipt => $composableBuilder(
    column: $table.receipt,
    builder: (column) => ColumnOrderings(column),
  );

  $OutboxJobsOrderingComposer get jobId {
    final $OutboxJobsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.jobId,
      referencedTable: $db.outboxJobs,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $OutboxJobsOrderingComposer(
            $db: $db,
            $table: $db.outboxJobs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SynthesisStateAnnotationComposer
    extends Composer<_$MemoryDatabase, SynthesisState> {
  $SynthesisStateAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get outcome =>
      $composableBuilder(column: $table.outcome, builder: (column) => column);

  GeneratedColumn<String> get reason =>
      $composableBuilder(column: $table.reason, builder: (column) => column);

  GeneratedColumn<String> get manifest =>
      $composableBuilder(column: $table.manifest, builder: (column) => column);

  GeneratedColumn<String> get receipt =>
      $composableBuilder(column: $table.receipt, builder: (column) => column);

  $OutboxJobsAnnotationComposer get jobId {
    final $OutboxJobsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.jobId,
      referencedTable: $db.outboxJobs,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $OutboxJobsAnnotationComposer(
            $db: $db,
            $table: $db.outboxJobs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SynthesisStateTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          SynthesisState,
          SynthesisStateData,
          $SynthesisStateFilterComposer,
          $SynthesisStateOrderingComposer,
          $SynthesisStateAnnotationComposer,
          $SynthesisStateCreateCompanionBuilder,
          $SynthesisStateUpdateCompanionBuilder,
          (SynthesisStateData, $SynthesisStateReferences),
          SynthesisStateData,
          PrefetchHooks Function({bool jobId})
        > {
  $SynthesisStateTableManager(_$MemoryDatabase db, SynthesisState table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $SynthesisStateFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $SynthesisStateOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $SynthesisStateAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> jobId = const Value.absent(),
                Value<String> outcome = const Value.absent(),
                Value<String?> reason = const Value.absent(),
                Value<String?> manifest = const Value.absent(),
                Value<String?> receipt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SynthesisStateCompanion(
                jobId: jobId,
                outcome: outcome,
                reason: reason,
                manifest: manifest,
                receipt: receipt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String jobId,
                required String outcome,
                Value<String?> reason = const Value.absent(),
                Value<String?> manifest = const Value.absent(),
                Value<String?> receipt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SynthesisStateCompanion.insert(
                jobId: jobId,
                outcome: outcome,
                reason: reason,
                manifest: manifest,
                receipt: receipt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<SynthesisState, SynthesisStateData>(table),
                  $SynthesisStateReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({jobId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (jobId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.jobId,
                                referencedTable: $SynthesisStateReferences
                                    ._jobIdTable(db),
                                referencedColumn: $SynthesisStateReferences
                                    ._jobIdTable(db)
                                    .id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $SynthesisStateProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      SynthesisState,
      SynthesisStateData,
      $SynthesisStateFilterComposer,
      $SynthesisStateOrderingComposer,
      $SynthesisStateAnnotationComposer,
      $SynthesisStateCreateCompanionBuilder,
      $SynthesisStateUpdateCompanionBuilder,
      (SynthesisStateData, $SynthesisStateReferences),
      SynthesisStateData,
      PrefetchHooks Function({bool jobId})
    >;
typedef $SynthesisProgressCreateCompanionBuilder =
    SynthesisProgressCompanion Function({
      required String jobId,
      required String meetingId,
      required String planKey,
      required String windows,
      required String results,
      Value<int> stageAttempts,
      Value<String?> proposal,
      Value<int> rowid,
    });
typedef $SynthesisProgressUpdateCompanionBuilder =
    SynthesisProgressCompanion Function({
      Value<String> jobId,
      Value<String> meetingId,
      Value<String> planKey,
      Value<String> windows,
      Value<String> results,
      Value<int> stageAttempts,
      Value<String?> proposal,
      Value<int> rowid,
    });

final class $SynthesisProgressReferences
    extends
        BaseReferences<
          _$MemoryDatabase,
          SynthesisProgress,
          SynthesisProgressData
        > {
  $SynthesisProgressReferences(super.$_db, super.$_table, super.$_typedResult);

  static OutboxJobs _jobIdTable(_$MemoryDatabase db) =>
      db.outboxJobs.createAlias('synthesis_progress__job_id__outbox_jobs__id');

  $OutboxJobsProcessedTableManager get jobId {
    final $_column = $_itemColumn<String>('job_id')!;

    final manager = $OutboxJobsTableManager(
      $_db,
      $_db.outboxJobs,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_jobIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $SynthesisProgressFilterComposer
    extends Composer<_$MemoryDatabase, SynthesisProgress> {
  $SynthesisProgressFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get meetingId => $composableBuilder(
    column: $table.meetingId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get planKey => $composableBuilder(
    column: $table.planKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get windows => $composableBuilder(
    column: $table.windows,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get results => $composableBuilder(
    column: $table.results,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get stageAttempts => $composableBuilder(
    column: $table.stageAttempts,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get proposal => $composableBuilder(
    column: $table.proposal,
    builder: (column) => ColumnFilters(column),
  );

  $OutboxJobsFilterComposer get jobId {
    final $OutboxJobsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.jobId,
      referencedTable: $db.outboxJobs,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $OutboxJobsFilterComposer(
            $db: $db,
            $table: $db.outboxJobs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SynthesisProgressOrderingComposer
    extends Composer<_$MemoryDatabase, SynthesisProgress> {
  $SynthesisProgressOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get meetingId => $composableBuilder(
    column: $table.meetingId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get planKey => $composableBuilder(
    column: $table.planKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get windows => $composableBuilder(
    column: $table.windows,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get results => $composableBuilder(
    column: $table.results,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get stageAttempts => $composableBuilder(
    column: $table.stageAttempts,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get proposal => $composableBuilder(
    column: $table.proposal,
    builder: (column) => ColumnOrderings(column),
  );

  $OutboxJobsOrderingComposer get jobId {
    final $OutboxJobsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.jobId,
      referencedTable: $db.outboxJobs,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $OutboxJobsOrderingComposer(
            $db: $db,
            $table: $db.outboxJobs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SynthesisProgressAnnotationComposer
    extends Composer<_$MemoryDatabase, SynthesisProgress> {
  $SynthesisProgressAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get meetingId =>
      $composableBuilder(column: $table.meetingId, builder: (column) => column);

  GeneratedColumn<String> get planKey =>
      $composableBuilder(column: $table.planKey, builder: (column) => column);

  GeneratedColumn<String> get windows =>
      $composableBuilder(column: $table.windows, builder: (column) => column);

  GeneratedColumn<String> get results =>
      $composableBuilder(column: $table.results, builder: (column) => column);

  GeneratedColumn<int> get stageAttempts => $composableBuilder(
    column: $table.stageAttempts,
    builder: (column) => column,
  );

  GeneratedColumn<String> get proposal =>
      $composableBuilder(column: $table.proposal, builder: (column) => column);

  $OutboxJobsAnnotationComposer get jobId {
    final $OutboxJobsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.jobId,
      referencedTable: $db.outboxJobs,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $OutboxJobsAnnotationComposer(
            $db: $db,
            $table: $db.outboxJobs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $SynthesisProgressTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          SynthesisProgress,
          SynthesisProgressData,
          $SynthesisProgressFilterComposer,
          $SynthesisProgressOrderingComposer,
          $SynthesisProgressAnnotationComposer,
          $SynthesisProgressCreateCompanionBuilder,
          $SynthesisProgressUpdateCompanionBuilder,
          (SynthesisProgressData, $SynthesisProgressReferences),
          SynthesisProgressData,
          PrefetchHooks Function({bool jobId})
        > {
  $SynthesisProgressTableManager(_$MemoryDatabase db, SynthesisProgress table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $SynthesisProgressFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $SynthesisProgressOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $SynthesisProgressAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> jobId = const Value.absent(),
                Value<String> meetingId = const Value.absent(),
                Value<String> planKey = const Value.absent(),
                Value<String> windows = const Value.absent(),
                Value<String> results = const Value.absent(),
                Value<int> stageAttempts = const Value.absent(),
                Value<String?> proposal = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SynthesisProgressCompanion(
                jobId: jobId,
                meetingId: meetingId,
                planKey: planKey,
                windows: windows,
                results: results,
                stageAttempts: stageAttempts,
                proposal: proposal,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String jobId,
                required String meetingId,
                required String planKey,
                required String windows,
                required String results,
                Value<int> stageAttempts = const Value.absent(),
                Value<String?> proposal = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SynthesisProgressCompanion.insert(
                jobId: jobId,
                meetingId: meetingId,
                planKey: planKey,
                windows: windows,
                results: results,
                stageAttempts: stageAttempts,
                proposal: proposal,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<SynthesisProgress, SynthesisProgressData>(table),
                  $SynthesisProgressReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({jobId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (jobId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.jobId,
                                referencedTable: $SynthesisProgressReferences
                                    ._jobIdTable(db),
                                referencedColumn: $SynthesisProgressReferences
                                    ._jobIdTable(db)
                                    .id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $SynthesisProgressProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      SynthesisProgress,
      SynthesisProgressData,
      $SynthesisProgressFilterComposer,
      $SynthesisProgressOrderingComposer,
      $SynthesisProgressAnnotationComposer,
      $SynthesisProgressCreateCompanionBuilder,
      $SynthesisProgressUpdateCompanionBuilder,
      (SynthesisProgressData, $SynthesisProgressReferences),
      SynthesisProgressData,
      PrefetchHooks Function({bool jobId})
    >;
typedef $SynthesisStageAdmissionsCreateCompanionBuilder =
    SynthesisStageAdmissionsCompanion Function({
      required String frontierKey,
      required int stage,
      Value<int> rowid,
    });
typedef $SynthesisStageAdmissionsUpdateCompanionBuilder =
    SynthesisStageAdmissionsCompanion Function({
      Value<String> frontierKey,
      Value<int> stage,
      Value<int> rowid,
    });

class $SynthesisStageAdmissionsFilterComposer
    extends Composer<_$MemoryDatabase, SynthesisStageAdmissions> {
  $SynthesisStageAdmissionsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get frontierKey => $composableBuilder(
    column: $table.frontierKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get stage => $composableBuilder(
    column: $table.stage,
    builder: (column) => ColumnFilters(column),
  );
}

class $SynthesisStageAdmissionsOrderingComposer
    extends Composer<_$MemoryDatabase, SynthesisStageAdmissions> {
  $SynthesisStageAdmissionsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get frontierKey => $composableBuilder(
    column: $table.frontierKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get stage => $composableBuilder(
    column: $table.stage,
    builder: (column) => ColumnOrderings(column),
  );
}

class $SynthesisStageAdmissionsAnnotationComposer
    extends Composer<_$MemoryDatabase, SynthesisStageAdmissions> {
  $SynthesisStageAdmissionsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get frontierKey => $composableBuilder(
    column: $table.frontierKey,
    builder: (column) => column,
  );

  GeneratedColumn<int> get stage =>
      $composableBuilder(column: $table.stage, builder: (column) => column);
}

class $SynthesisStageAdmissionsTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          SynthesisStageAdmissions,
          SynthesisStageAdmission,
          $SynthesisStageAdmissionsFilterComposer,
          $SynthesisStageAdmissionsOrderingComposer,
          $SynthesisStageAdmissionsAnnotationComposer,
          $SynthesisStageAdmissionsCreateCompanionBuilder,
          $SynthesisStageAdmissionsUpdateCompanionBuilder,
          (
            SynthesisStageAdmission,
            BaseReferences<
              _$MemoryDatabase,
              SynthesisStageAdmissions,
              SynthesisStageAdmission
            >,
          ),
          SynthesisStageAdmission,
          PrefetchHooks Function()
        > {
  $SynthesisStageAdmissionsTableManager(
    _$MemoryDatabase db,
    SynthesisStageAdmissions table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $SynthesisStageAdmissionsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $SynthesisStageAdmissionsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $SynthesisStageAdmissionsAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> frontierKey = const Value.absent(),
                Value<int> stage = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SynthesisStageAdmissionsCompanion(
                frontierKey: frontierKey,
                stage: stage,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String frontierKey,
                required int stage,
                Value<int> rowid = const Value.absent(),
              }) => SynthesisStageAdmissionsCompanion.insert(
                frontierKey: frontierKey,
                stage: stage,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<
                    SynthesisStageAdmissions,
                    SynthesisStageAdmission
                  >(table),
                  BaseReferences<
                    _$MemoryDatabase,
                    SynthesisStageAdmissions,
                    SynthesisStageAdmission
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $SynthesisStageAdmissionsProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      SynthesisStageAdmissions,
      SynthesisStageAdmission,
      $SynthesisStageAdmissionsFilterComposer,
      $SynthesisStageAdmissionsOrderingComposer,
      $SynthesisStageAdmissionsAnnotationComposer,
      $SynthesisStageAdmissionsCreateCompanionBuilder,
      $SynthesisStageAdmissionsUpdateCompanionBuilder,
      (
        SynthesisStageAdmission,
        BaseReferences<
          _$MemoryDatabase,
          SynthesisStageAdmissions,
          SynthesisStageAdmission
        >,
      ),
      SynthesisStageAdmission,
      PrefetchHooks Function()
    >;
typedef $ArchiveIdentityCreateCompanionBuilder =
    ArchiveIdentityCompanion Function({
      Value<int> id,
      required String identity,
    });
typedef $ArchiveIdentityUpdateCompanionBuilder =
    ArchiveIdentityCompanion Function({Value<int> id, Value<String> identity});

class $ArchiveIdentityFilterComposer
    extends Composer<_$MemoryDatabase, ArchiveIdentity> {
  $ArchiveIdentityFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get identity => $composableBuilder(
    column: $table.identity,
    builder: (column) => ColumnFilters(column),
  );
}

class $ArchiveIdentityOrderingComposer
    extends Composer<_$MemoryDatabase, ArchiveIdentity> {
  $ArchiveIdentityOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get identity => $composableBuilder(
    column: $table.identity,
    builder: (column) => ColumnOrderings(column),
  );
}

class $ArchiveIdentityAnnotationComposer
    extends Composer<_$MemoryDatabase, ArchiveIdentity> {
  $ArchiveIdentityAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get identity =>
      $composableBuilder(column: $table.identity, builder: (column) => column);
}

class $ArchiveIdentityTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          ArchiveIdentity,
          ArchiveIdentityData,
          $ArchiveIdentityFilterComposer,
          $ArchiveIdentityOrderingComposer,
          $ArchiveIdentityAnnotationComposer,
          $ArchiveIdentityCreateCompanionBuilder,
          $ArchiveIdentityUpdateCompanionBuilder,
          (
            ArchiveIdentityData,
            BaseReferences<
              _$MemoryDatabase,
              ArchiveIdentity,
              ArchiveIdentityData
            >,
          ),
          ArchiveIdentityData,
          PrefetchHooks Function()
        > {
  $ArchiveIdentityTableManager(_$MemoryDatabase db, ArchiveIdentity table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $ArchiveIdentityFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $ArchiveIdentityOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $ArchiveIdentityAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> identity = const Value.absent(),
              }) => ArchiveIdentityCompanion(id: id, identity: identity),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String identity,
              }) => ArchiveIdentityCompanion.insert(id: id, identity: identity),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<ArchiveIdentity, ArchiveIdentityData>(table),
                  BaseReferences<
                    _$MemoryDatabase,
                    ArchiveIdentity,
                    ArchiveIdentityData
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $ArchiveIdentityProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      ArchiveIdentity,
      ArchiveIdentityData,
      $ArchiveIdentityFilterComposer,
      $ArchiveIdentityOrderingComposer,
      $ArchiveIdentityAnnotationComposer,
      $ArchiveIdentityCreateCompanionBuilder,
      $ArchiveIdentityUpdateCompanionBuilder,
      (
        ArchiveIdentityData,
        BaseReferences<_$MemoryDatabase, ArchiveIdentity, ArchiveIdentityData>,
      ),
      ArchiveIdentityData,
      PrefetchHooks Function()
    >;
typedef $MeetingSpeakerNamesCreateCompanionBuilder =
    MeetingSpeakerNamesCompanion Function({
      required String meetingId,
      required String track,
      required String speakerKey,
      Value<String?> displayName,
      required int revision,
      required int createdAt,
      required int updatedAt,
      Value<int> rowid,
    });
typedef $MeetingSpeakerNamesUpdateCompanionBuilder =
    MeetingSpeakerNamesCompanion Function({
      Value<String> meetingId,
      Value<String> track,
      Value<String> speakerKey,
      Value<String?> displayName,
      Value<int> revision,
      Value<int> createdAt,
      Value<int> updatedAt,
      Value<int> rowid,
    });

final class $MeetingSpeakerNamesReferences
    extends
        BaseReferences<
          _$MemoryDatabase,
          MeetingSpeakerNames,
          MeetingSpeakerNameRow
        > {
  $MeetingSpeakerNamesReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static MeetingRecords _meetingIdTable(_$MemoryDatabase db) => db
      .meetingRecords
      .createAlias('meeting_speaker_names__meeting_id__meeting_records__id');

  $MeetingRecordsProcessedTableManager get meetingId {
    final $_column = $_itemColumn<String>('meeting_id')!;

    final manager = $MeetingRecordsTableManager(
      $_db,
      $_db.meetingRecords,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_meetingIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $MeetingSpeakerNamesFilterComposer
    extends Composer<_$MemoryDatabase, MeetingSpeakerNames> {
  $MeetingSpeakerNamesFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get track => $composableBuilder(
    column: $table.track,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get speakerKey => $composableBuilder(
    column: $table.speakerKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  $MeetingRecordsFilterComposer get meetingId {
    final $MeetingRecordsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.meetingId,
      referencedTable: $db.meetingRecords,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $MeetingRecordsFilterComposer(
            $db: $db,
            $table: $db.meetingRecords,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $MeetingSpeakerNamesOrderingComposer
    extends Composer<_$MemoryDatabase, MeetingSpeakerNames> {
  $MeetingSpeakerNamesOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get track => $composableBuilder(
    column: $table.track,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get speakerKey => $composableBuilder(
    column: $table.speakerKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  $MeetingRecordsOrderingComposer get meetingId {
    final $MeetingRecordsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.meetingId,
      referencedTable: $db.meetingRecords,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $MeetingRecordsOrderingComposer(
            $db: $db,
            $table: $db.meetingRecords,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $MeetingSpeakerNamesAnnotationComposer
    extends Composer<_$MemoryDatabase, MeetingSpeakerNames> {
  $MeetingSpeakerNamesAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get track =>
      $composableBuilder(column: $table.track, builder: (column) => column);

  GeneratedColumn<String> get speakerKey => $composableBuilder(
    column: $table.speakerKey,
    builder: (column) => column,
  );

  GeneratedColumn<String> get displayName => $composableBuilder(
    column: $table.displayName,
    builder: (column) => column,
  );

  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  $MeetingRecordsAnnotationComposer get meetingId {
    final $MeetingRecordsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.meetingId,
      referencedTable: $db.meetingRecords,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $MeetingRecordsAnnotationComposer(
            $db: $db,
            $table: $db.meetingRecords,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $MeetingSpeakerNamesTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          MeetingSpeakerNames,
          MeetingSpeakerNameRow,
          $MeetingSpeakerNamesFilterComposer,
          $MeetingSpeakerNamesOrderingComposer,
          $MeetingSpeakerNamesAnnotationComposer,
          $MeetingSpeakerNamesCreateCompanionBuilder,
          $MeetingSpeakerNamesUpdateCompanionBuilder,
          (MeetingSpeakerNameRow, $MeetingSpeakerNamesReferences),
          MeetingSpeakerNameRow,
          PrefetchHooks Function({bool meetingId})
        > {
  $MeetingSpeakerNamesTableManager(
    _$MemoryDatabase db,
    MeetingSpeakerNames table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $MeetingSpeakerNamesFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $MeetingSpeakerNamesOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $MeetingSpeakerNamesAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> meetingId = const Value.absent(),
                Value<String> track = const Value.absent(),
                Value<String> speakerKey = const Value.absent(),
                Value<String?> displayName = const Value.absent(),
                Value<int> revision = const Value.absent(),
                Value<int> createdAt = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => MeetingSpeakerNamesCompanion(
                meetingId: meetingId,
                track: track,
                speakerKey: speakerKey,
                displayName: displayName,
                revision: revision,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String meetingId,
                required String track,
                required String speakerKey,
                Value<String?> displayName = const Value.absent(),
                required int revision,
                required int createdAt,
                required int updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => MeetingSpeakerNamesCompanion.insert(
                meetingId: meetingId,
                track: track,
                speakerKey: speakerKey,
                displayName: displayName,
                revision: revision,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<MeetingSpeakerNames, MeetingSpeakerNameRow>(
                    table,
                  ),
                  $MeetingSpeakerNamesReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({meetingId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (meetingId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.meetingId,
                                referencedTable: $MeetingSpeakerNamesReferences
                                    ._meetingIdTable(db),
                                referencedColumn: $MeetingSpeakerNamesReferences
                                    ._meetingIdTable(db)
                                    .id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $MeetingSpeakerNamesProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      MeetingSpeakerNames,
      MeetingSpeakerNameRow,
      $MeetingSpeakerNamesFilterComposer,
      $MeetingSpeakerNamesOrderingComposer,
      $MeetingSpeakerNamesAnnotationComposer,
      $MeetingSpeakerNamesCreateCompanionBuilder,
      $MeetingSpeakerNamesUpdateCompanionBuilder,
      (MeetingSpeakerNameRow, $MeetingSpeakerNamesReferences),
      MeetingSpeakerNameRow,
      PrefetchHooks Function({bool meetingId})
    >;
typedef $RetrievalChunksCreateCompanionBuilder =
    RetrievalChunksCompanion Function({
      required String sourceId,
      required int revision,
      required int chunkIndex,
      required int startChar,
      required int endChar,
      Value<int?> offsetStartMs,
      Value<int?> offsetEndMs,
      Value<int> openEnd,
      required String speakers,
      required String body,
      Value<String?> languages,
      Value<String?> speakerNames,
      Value<int> rowid,
    });
typedef $RetrievalChunksUpdateCompanionBuilder =
    RetrievalChunksCompanion Function({
      Value<String> sourceId,
      Value<int> revision,
      Value<int> chunkIndex,
      Value<int> startChar,
      Value<int> endChar,
      Value<int?> offsetStartMs,
      Value<int?> offsetEndMs,
      Value<int> openEnd,
      Value<String> speakers,
      Value<String> body,
      Value<String?> languages,
      Value<String?> speakerNames,
      Value<int> rowid,
    });

class $RetrievalChunksFilterComposer
    extends Composer<_$MemoryDatabase, RetrievalChunks> {
  $RetrievalChunksFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get sourceId => $composableBuilder(
    column: $table.sourceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get chunkIndex => $composableBuilder(
    column: $table.chunkIndex,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get startChar => $composableBuilder(
    column: $table.startChar,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get endChar => $composableBuilder(
    column: $table.endChar,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get offsetStartMs => $composableBuilder(
    column: $table.offsetStartMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get offsetEndMs => $composableBuilder(
    column: $table.offsetEndMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get openEnd => $composableBuilder(
    column: $table.openEnd,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get speakers => $composableBuilder(
    column: $table.speakers,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get languages => $composableBuilder(
    column: $table.languages,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get speakerNames => $composableBuilder(
    column: $table.speakerNames,
    builder: (column) => ColumnFilters(column),
  );
}

class $RetrievalChunksOrderingComposer
    extends Composer<_$MemoryDatabase, RetrievalChunks> {
  $RetrievalChunksOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get sourceId => $composableBuilder(
    column: $table.sourceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get chunkIndex => $composableBuilder(
    column: $table.chunkIndex,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get startChar => $composableBuilder(
    column: $table.startChar,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get endChar => $composableBuilder(
    column: $table.endChar,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get offsetStartMs => $composableBuilder(
    column: $table.offsetStartMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get offsetEndMs => $composableBuilder(
    column: $table.offsetEndMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get openEnd => $composableBuilder(
    column: $table.openEnd,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get speakers => $composableBuilder(
    column: $table.speakers,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get languages => $composableBuilder(
    column: $table.languages,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get speakerNames => $composableBuilder(
    column: $table.speakerNames,
    builder: (column) => ColumnOrderings(column),
  );
}

class $RetrievalChunksAnnotationComposer
    extends Composer<_$MemoryDatabase, RetrievalChunks> {
  $RetrievalChunksAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get sourceId =>
      $composableBuilder(column: $table.sourceId, builder: (column) => column);

  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<int> get chunkIndex => $composableBuilder(
    column: $table.chunkIndex,
    builder: (column) => column,
  );

  GeneratedColumn<int> get startChar =>
      $composableBuilder(column: $table.startChar, builder: (column) => column);

  GeneratedColumn<int> get endChar =>
      $composableBuilder(column: $table.endChar, builder: (column) => column);

  GeneratedColumn<int> get offsetStartMs => $composableBuilder(
    column: $table.offsetStartMs,
    builder: (column) => column,
  );

  GeneratedColumn<int> get offsetEndMs => $composableBuilder(
    column: $table.offsetEndMs,
    builder: (column) => column,
  );

  GeneratedColumn<int> get openEnd =>
      $composableBuilder(column: $table.openEnd, builder: (column) => column);

  GeneratedColumn<String> get speakers =>
      $composableBuilder(column: $table.speakers, builder: (column) => column);

  GeneratedColumn<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => column);

  GeneratedColumn<String> get languages =>
      $composableBuilder(column: $table.languages, builder: (column) => column);

  GeneratedColumn<String> get speakerNames => $composableBuilder(
    column: $table.speakerNames,
    builder: (column) => column,
  );
}

class $RetrievalChunksTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          RetrievalChunks,
          SourceChunkRow,
          $RetrievalChunksFilterComposer,
          $RetrievalChunksOrderingComposer,
          $RetrievalChunksAnnotationComposer,
          $RetrievalChunksCreateCompanionBuilder,
          $RetrievalChunksUpdateCompanionBuilder,
          (
            SourceChunkRow,
            BaseReferences<_$MemoryDatabase, RetrievalChunks, SourceChunkRow>,
          ),
          SourceChunkRow,
          PrefetchHooks Function()
        > {
  $RetrievalChunksTableManager(_$MemoryDatabase db, RetrievalChunks table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $RetrievalChunksFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $RetrievalChunksOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $RetrievalChunksAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> sourceId = const Value.absent(),
                Value<int> revision = const Value.absent(),
                Value<int> chunkIndex = const Value.absent(),
                Value<int> startChar = const Value.absent(),
                Value<int> endChar = const Value.absent(),
                Value<int?> offsetStartMs = const Value.absent(),
                Value<int?> offsetEndMs = const Value.absent(),
                Value<int> openEnd = const Value.absent(),
                Value<String> speakers = const Value.absent(),
                Value<String> body = const Value.absent(),
                Value<String?> languages = const Value.absent(),
                Value<String?> speakerNames = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RetrievalChunksCompanion(
                sourceId: sourceId,
                revision: revision,
                chunkIndex: chunkIndex,
                startChar: startChar,
                endChar: endChar,
                offsetStartMs: offsetStartMs,
                offsetEndMs: offsetEndMs,
                openEnd: openEnd,
                speakers: speakers,
                body: body,
                languages: languages,
                speakerNames: speakerNames,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String sourceId,
                required int revision,
                required int chunkIndex,
                required int startChar,
                required int endChar,
                Value<int?> offsetStartMs = const Value.absent(),
                Value<int?> offsetEndMs = const Value.absent(),
                Value<int> openEnd = const Value.absent(),
                required String speakers,
                required String body,
                Value<String?> languages = const Value.absent(),
                Value<String?> speakerNames = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RetrievalChunksCompanion.insert(
                sourceId: sourceId,
                revision: revision,
                chunkIndex: chunkIndex,
                startChar: startChar,
                endChar: endChar,
                offsetStartMs: offsetStartMs,
                offsetEndMs: offsetEndMs,
                openEnd: openEnd,
                speakers: speakers,
                body: body,
                languages: languages,
                speakerNames: speakerNames,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<RetrievalChunks, SourceChunkRow>(table),
                  BaseReferences<
                    _$MemoryDatabase,
                    RetrievalChunks,
                    SourceChunkRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $RetrievalChunksProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      RetrievalChunks,
      SourceChunkRow,
      $RetrievalChunksFilterComposer,
      $RetrievalChunksOrderingComposer,
      $RetrievalChunksAnnotationComposer,
      $RetrievalChunksCreateCompanionBuilder,
      $RetrievalChunksUpdateCompanionBuilder,
      (
        SourceChunkRow,
        BaseReferences<_$MemoryDatabase, RetrievalChunks, SourceChunkRow>,
      ),
      SourceChunkRow,
      PrefetchHooks Function()
    >;
typedef $RetrievalFtsCreateCompanionBuilder =
    RetrievalFtsCompanion Function({
      required String body,
      required String speakers,
      required String sourceId,
      required String revision,
      required String chunkIndex,
      Value<int> rowid,
    });
typedef $RetrievalFtsUpdateCompanionBuilder =
    RetrievalFtsCompanion Function({
      Value<String> body,
      Value<String> speakers,
      Value<String> sourceId,
      Value<String> revision,
      Value<String> chunkIndex,
      Value<int> rowid,
    });

class $RetrievalFtsFilterComposer
    extends Composer<_$MemoryDatabase, RetrievalFts> {
  $RetrievalFtsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get speakers => $composableBuilder(
    column: $table.speakers,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sourceId => $composableBuilder(
    column: $table.sourceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get chunkIndex => $composableBuilder(
    column: $table.chunkIndex,
    builder: (column) => ColumnFilters(column),
  );
}

class $RetrievalFtsOrderingComposer
    extends Composer<_$MemoryDatabase, RetrievalFts> {
  $RetrievalFtsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get speakers => $composableBuilder(
    column: $table.speakers,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sourceId => $composableBuilder(
    column: $table.sourceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get chunkIndex => $composableBuilder(
    column: $table.chunkIndex,
    builder: (column) => ColumnOrderings(column),
  );
}

class $RetrievalFtsAnnotationComposer
    extends Composer<_$MemoryDatabase, RetrievalFts> {
  $RetrievalFtsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => column);

  GeneratedColumn<String> get speakers =>
      $composableBuilder(column: $table.speakers, builder: (column) => column);

  GeneratedColumn<String> get sourceId =>
      $composableBuilder(column: $table.sourceId, builder: (column) => column);

  GeneratedColumn<String> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<String> get chunkIndex => $composableBuilder(
    column: $table.chunkIndex,
    builder: (column) => column,
  );
}

class $RetrievalFtsTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          RetrievalFts,
          RetrievalFt,
          $RetrievalFtsFilterComposer,
          $RetrievalFtsOrderingComposer,
          $RetrievalFtsAnnotationComposer,
          $RetrievalFtsCreateCompanionBuilder,
          $RetrievalFtsUpdateCompanionBuilder,
          (
            RetrievalFt,
            BaseReferences<_$MemoryDatabase, RetrievalFts, RetrievalFt>,
          ),
          RetrievalFt,
          PrefetchHooks Function()
        > {
  $RetrievalFtsTableManager(_$MemoryDatabase db, RetrievalFts table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $RetrievalFtsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $RetrievalFtsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $RetrievalFtsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> body = const Value.absent(),
                Value<String> speakers = const Value.absent(),
                Value<String> sourceId = const Value.absent(),
                Value<String> revision = const Value.absent(),
                Value<String> chunkIndex = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RetrievalFtsCompanion(
                body: body,
                speakers: speakers,
                sourceId: sourceId,
                revision: revision,
                chunkIndex: chunkIndex,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String body,
                required String speakers,
                required String sourceId,
                required String revision,
                required String chunkIndex,
                Value<int> rowid = const Value.absent(),
              }) => RetrievalFtsCompanion.insert(
                body: body,
                speakers: speakers,
                sourceId: sourceId,
                revision: revision,
                chunkIndex: chunkIndex,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<RetrievalFts, RetrievalFt>(table),
                  BaseReferences<_$MemoryDatabase, RetrievalFts, RetrievalFt>(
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

typedef $RetrievalFtsProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      RetrievalFts,
      RetrievalFt,
      $RetrievalFtsFilterComposer,
      $RetrievalFtsOrderingComposer,
      $RetrievalFtsAnnotationComposer,
      $RetrievalFtsCreateCompanionBuilder,
      $RetrievalFtsUpdateCompanionBuilder,
      (
        RetrievalFt,
        BaseReferences<_$MemoryDatabase, RetrievalFts, RetrievalFt>,
      ),
      RetrievalFt,
      PrefetchHooks Function()
    >;
typedef $DerivedIndexesCreateCompanionBuilder =
    DerivedIndexesCompanion Function({
      required String name,
      required String version,
      Value<int> rowid,
    });
typedef $DerivedIndexesUpdateCompanionBuilder =
    DerivedIndexesCompanion Function({
      Value<String> name,
      Value<String> version,
      Value<int> rowid,
    });

class $DerivedIndexesFilterComposer
    extends Composer<_$MemoryDatabase, DerivedIndexes> {
  $DerivedIndexesFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnFilters(column),
  );
}

class $DerivedIndexesOrderingComposer
    extends Composer<_$MemoryDatabase, DerivedIndexes> {
  $DerivedIndexesOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnOrderings(column),
  );
}

class $DerivedIndexesAnnotationComposer
    extends Composer<_$MemoryDatabase, DerivedIndexes> {
  $DerivedIndexesAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get version =>
      $composableBuilder(column: $table.version, builder: (column) => column);
}

class $DerivedIndexesTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          DerivedIndexes,
          DerivedIndexRow,
          $DerivedIndexesFilterComposer,
          $DerivedIndexesOrderingComposer,
          $DerivedIndexesAnnotationComposer,
          $DerivedIndexesCreateCompanionBuilder,
          $DerivedIndexesUpdateCompanionBuilder,
          (
            DerivedIndexRow,
            BaseReferences<_$MemoryDatabase, DerivedIndexes, DerivedIndexRow>,
          ),
          DerivedIndexRow,
          PrefetchHooks Function()
        > {
  $DerivedIndexesTableManager(_$MemoryDatabase db, DerivedIndexes table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $DerivedIndexesFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $DerivedIndexesOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $DerivedIndexesAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> name = const Value.absent(),
                Value<String> version = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DerivedIndexesCompanion(
                name: name,
                version: version,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String name,
                required String version,
                Value<int> rowid = const Value.absent(),
              }) => DerivedIndexesCompanion.insert(
                name: name,
                version: version,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<DerivedIndexes, DerivedIndexRow>(table),
                  BaseReferences<
                    _$MemoryDatabase,
                    DerivedIndexes,
                    DerivedIndexRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $DerivedIndexesProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      DerivedIndexes,
      DerivedIndexRow,
      $DerivedIndexesFilterComposer,
      $DerivedIndexesOrderingComposer,
      $DerivedIndexesAnnotationComposer,
      $DerivedIndexesCreateCompanionBuilder,
      $DerivedIndexesUpdateCompanionBuilder,
      (
        DerivedIndexRow,
        BaseReferences<_$MemoryDatabase, DerivedIndexes, DerivedIndexRow>,
      ),
      DerivedIndexRow,
      PrefetchHooks Function()
    >;
typedef $DerivedIndexSkipsCreateCompanionBuilder =
    DerivedIndexSkipsCompanion Function({
      required String sourceId,
      required int revision,
      required String code,
      Value<int> rowid,
    });
typedef $DerivedIndexSkipsUpdateCompanionBuilder =
    DerivedIndexSkipsCompanion Function({
      Value<String> sourceId,
      Value<int> revision,
      Value<String> code,
      Value<int> rowid,
    });

class $DerivedIndexSkipsFilterComposer
    extends Composer<_$MemoryDatabase, DerivedIndexSkips> {
  $DerivedIndexSkipsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get sourceId => $composableBuilder(
    column: $table.sourceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get code => $composableBuilder(
    column: $table.code,
    builder: (column) => ColumnFilters(column),
  );
}

class $DerivedIndexSkipsOrderingComposer
    extends Composer<_$MemoryDatabase, DerivedIndexSkips> {
  $DerivedIndexSkipsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get sourceId => $composableBuilder(
    column: $table.sourceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get revision => $composableBuilder(
    column: $table.revision,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get code => $composableBuilder(
    column: $table.code,
    builder: (column) => ColumnOrderings(column),
  );
}

class $DerivedIndexSkipsAnnotationComposer
    extends Composer<_$MemoryDatabase, DerivedIndexSkips> {
  $DerivedIndexSkipsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get sourceId =>
      $composableBuilder(column: $table.sourceId, builder: (column) => column);

  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<String> get code =>
      $composableBuilder(column: $table.code, builder: (column) => column);
}

class $DerivedIndexSkipsTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          DerivedIndexSkips,
          DerivedIndexSkipRow,
          $DerivedIndexSkipsFilterComposer,
          $DerivedIndexSkipsOrderingComposer,
          $DerivedIndexSkipsAnnotationComposer,
          $DerivedIndexSkipsCreateCompanionBuilder,
          $DerivedIndexSkipsUpdateCompanionBuilder,
          (
            DerivedIndexSkipRow,
            BaseReferences<
              _$MemoryDatabase,
              DerivedIndexSkips,
              DerivedIndexSkipRow
            >,
          ),
          DerivedIndexSkipRow,
          PrefetchHooks Function()
        > {
  $DerivedIndexSkipsTableManager(_$MemoryDatabase db, DerivedIndexSkips table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $DerivedIndexSkipsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $DerivedIndexSkipsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $DerivedIndexSkipsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> sourceId = const Value.absent(),
                Value<int> revision = const Value.absent(),
                Value<String> code = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DerivedIndexSkipsCompanion(
                sourceId: sourceId,
                revision: revision,
                code: code,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String sourceId,
                required int revision,
                required String code,
                Value<int> rowid = const Value.absent(),
              }) => DerivedIndexSkipsCompanion.insert(
                sourceId: sourceId,
                revision: revision,
                code: code,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<DerivedIndexSkips, DerivedIndexSkipRow>(table),
                  BaseReferences<
                    _$MemoryDatabase,
                    DerivedIndexSkips,
                    DerivedIndexSkipRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $DerivedIndexSkipsProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      DerivedIndexSkips,
      DerivedIndexSkipRow,
      $DerivedIndexSkipsFilterComposer,
      $DerivedIndexSkipsOrderingComposer,
      $DerivedIndexSkipsAnnotationComposer,
      $DerivedIndexSkipsCreateCompanionBuilder,
      $DerivedIndexSkipsUpdateCompanionBuilder,
      (
        DerivedIndexSkipRow,
        BaseReferences<
          _$MemoryDatabase,
          DerivedIndexSkips,
          DerivedIndexSkipRow
        >,
      ),
      DerivedIndexSkipRow,
      PrefetchHooks Function()
    >;
typedef $EmbeddingPlansCreateCompanionBuilder =
    EmbeddingPlansCompanion Function({
      required String generationId,
      required String sourceId,
      required int sourceRevision,
      required String contentHash,
      required String manifestHash,
      required int chunkCount,
      Value<int> rowid,
    });
typedef $EmbeddingPlansUpdateCompanionBuilder =
    EmbeddingPlansCompanion Function({
      Value<String> generationId,
      Value<String> sourceId,
      Value<int> sourceRevision,
      Value<String> contentHash,
      Value<String> manifestHash,
      Value<int> chunkCount,
      Value<int> rowid,
    });

final class $EmbeddingPlansReferences
    extends BaseReferences<_$MemoryDatabase, EmbeddingPlans, EmbeddingPlan> {
  $EmbeddingPlansReferences(super.$_db, super.$_table, super.$_typedResult);

  static EmbeddingGenerations _generationIdTable(_$MemoryDatabase db) => db
      .embeddingGenerations
      .createAlias('embedding_plans__generation_id__embedding_generations__id');

  $EmbeddingGenerationsProcessedTableManager get generationId {
    final $_column = $_itemColumn<String>('generation_id')!;

    final manager = $EmbeddingGenerationsTableManager(
      $_db,
      $_db.embeddingGenerations,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_generationIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static SourceHeads _sourceIdTable(_$MemoryDatabase db) => db.sourceHeads
      .createAlias('embedding_plans__source_id__source_heads__id');

  $SourceHeadsProcessedTableManager get sourceId {
    final $_column = $_itemColumn<String>('source_id')!;

    final manager = $SourceHeadsTableManager(
      $_db,
      $_db.sourceHeads,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_sourceIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $EmbeddingPlansFilterComposer
    extends Composer<_$MemoryDatabase, EmbeddingPlans> {
  $EmbeddingPlansFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get sourceRevision => $composableBuilder(
    column: $table.sourceRevision,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get contentHash => $composableBuilder(
    column: $table.contentHash,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get manifestHash => $composableBuilder(
    column: $table.manifestHash,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get chunkCount => $composableBuilder(
    column: $table.chunkCount,
    builder: (column) => ColumnFilters(column),
  );

  $EmbeddingGenerationsFilterComposer get generationId {
    final $EmbeddingGenerationsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.generationId,
      referencedTable: $db.embeddingGenerations,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingGenerationsFilterComposer(
            $db: $db,
            $table: $db.embeddingGenerations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $SourceHeadsFilterComposer get sourceId {
    final $SourceHeadsFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceId,
      referencedTable: $db.sourceHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceHeadsFilterComposer(
            $db: $db,
            $table: $db.sourceHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $EmbeddingPlansOrderingComposer
    extends Composer<_$MemoryDatabase, EmbeddingPlans> {
  $EmbeddingPlansOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get sourceRevision => $composableBuilder(
    column: $table.sourceRevision,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get contentHash => $composableBuilder(
    column: $table.contentHash,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get manifestHash => $composableBuilder(
    column: $table.manifestHash,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get chunkCount => $composableBuilder(
    column: $table.chunkCount,
    builder: (column) => ColumnOrderings(column),
  );

  $EmbeddingGenerationsOrderingComposer get generationId {
    final $EmbeddingGenerationsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.generationId,
      referencedTable: $db.embeddingGenerations,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingGenerationsOrderingComposer(
            $db: $db,
            $table: $db.embeddingGenerations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $SourceHeadsOrderingComposer get sourceId {
    final $SourceHeadsOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceId,
      referencedTable: $db.sourceHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceHeadsOrderingComposer(
            $db: $db,
            $table: $db.sourceHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $EmbeddingPlansAnnotationComposer
    extends Composer<_$MemoryDatabase, EmbeddingPlans> {
  $EmbeddingPlansAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get sourceRevision => $composableBuilder(
    column: $table.sourceRevision,
    builder: (column) => column,
  );

  GeneratedColumn<String> get contentHash => $composableBuilder(
    column: $table.contentHash,
    builder: (column) => column,
  );

  GeneratedColumn<String> get manifestHash => $composableBuilder(
    column: $table.manifestHash,
    builder: (column) => column,
  );

  GeneratedColumn<int> get chunkCount => $composableBuilder(
    column: $table.chunkCount,
    builder: (column) => column,
  );

  $EmbeddingGenerationsAnnotationComposer get generationId {
    final $EmbeddingGenerationsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.generationId,
      referencedTable: $db.embeddingGenerations,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $EmbeddingGenerationsAnnotationComposer(
            $db: $db,
            $table: $db.embeddingGenerations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $SourceHeadsAnnotationComposer get sourceId {
    final $SourceHeadsAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceId,
      referencedTable: $db.sourceHeads,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $SourceHeadsAnnotationComposer(
            $db: $db,
            $table: $db.sourceHeads,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $EmbeddingPlansTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          EmbeddingPlans,
          EmbeddingPlan,
          $EmbeddingPlansFilterComposer,
          $EmbeddingPlansOrderingComposer,
          $EmbeddingPlansAnnotationComposer,
          $EmbeddingPlansCreateCompanionBuilder,
          $EmbeddingPlansUpdateCompanionBuilder,
          (EmbeddingPlan, $EmbeddingPlansReferences),
          EmbeddingPlan,
          PrefetchHooks Function({bool generationId, bool sourceId})
        > {
  $EmbeddingPlansTableManager(_$MemoryDatabase db, EmbeddingPlans table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $EmbeddingPlansFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $EmbeddingPlansOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $EmbeddingPlansAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> generationId = const Value.absent(),
                Value<String> sourceId = const Value.absent(),
                Value<int> sourceRevision = const Value.absent(),
                Value<String> contentHash = const Value.absent(),
                Value<String> manifestHash = const Value.absent(),
                Value<int> chunkCount = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => EmbeddingPlansCompanion(
                generationId: generationId,
                sourceId: sourceId,
                sourceRevision: sourceRevision,
                contentHash: contentHash,
                manifestHash: manifestHash,
                chunkCount: chunkCount,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String generationId,
                required String sourceId,
                required int sourceRevision,
                required String contentHash,
                required String manifestHash,
                required int chunkCount,
                Value<int> rowid = const Value.absent(),
              }) => EmbeddingPlansCompanion.insert(
                generationId: generationId,
                sourceId: sourceId,
                sourceRevision: sourceRevision,
                contentHash: contentHash,
                manifestHash: manifestHash,
                chunkCount: chunkCount,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<EmbeddingPlans, EmbeddingPlan>(table),
                  $EmbeddingPlansReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({generationId = false, sourceId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (generationId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.generationId,
                                referencedTable: $EmbeddingPlansReferences
                                    ._generationIdTable(db),
                                referencedColumn: $EmbeddingPlansReferences
                                    ._generationIdTable(db)
                                    .id,
                              )
                              as T;
                    }
                    if (sourceId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.sourceId,
                                referencedTable: $EmbeddingPlansReferences
                                    ._sourceIdTable(db),
                                referencedColumn: $EmbeddingPlansReferences
                                    ._sourceIdTable(db)
                                    .id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $EmbeddingPlansProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      EmbeddingPlans,
      EmbeddingPlan,
      $EmbeddingPlansFilterComposer,
      $EmbeddingPlansOrderingComposer,
      $EmbeddingPlansAnnotationComposer,
      $EmbeddingPlansCreateCompanionBuilder,
      $EmbeddingPlansUpdateCompanionBuilder,
      (EmbeddingPlan, $EmbeddingPlansReferences),
      EmbeddingPlan,
      PrefetchHooks Function({bool generationId, bool sourceId})
    >;
typedef $EmbeddingSpansCreateCompanionBuilder =
    EmbeddingSpansCompanion Function({
      required String generationId,
      required String sourceId,
      required int ordinal,
      required int part,
      required int startUtf16,
      required int endUtf16,
      required String textHash,
      required String preparedHash,
      required int tokenCount,
      Value<String?> vector,
      Value<int> rowid,
    });
typedef $EmbeddingSpansUpdateCompanionBuilder =
    EmbeddingSpansCompanion Function({
      Value<String> generationId,
      Value<String> sourceId,
      Value<int> ordinal,
      Value<int> part,
      Value<int> startUtf16,
      Value<int> endUtf16,
      Value<String> textHash,
      Value<String> preparedHash,
      Value<int> tokenCount,
      Value<String?> vector,
      Value<int> rowid,
    });

class $EmbeddingSpansFilterComposer
    extends Composer<_$MemoryDatabase, EmbeddingSpans> {
  $EmbeddingSpansFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get generationId => $composableBuilder(
    column: $table.generationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sourceId => $composableBuilder(
    column: $table.sourceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get ordinal => $composableBuilder(
    column: $table.ordinal,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get part => $composableBuilder(
    column: $table.part,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get startUtf16 => $composableBuilder(
    column: $table.startUtf16,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get endUtf16 => $composableBuilder(
    column: $table.endUtf16,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get textHash => $composableBuilder(
    column: $table.textHash,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get preparedHash => $composableBuilder(
    column: $table.preparedHash,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get tokenCount => $composableBuilder(
    column: $table.tokenCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get vector => $composableBuilder(
    column: $table.vector,
    builder: (column) => ColumnFilters(column),
  );
}

class $EmbeddingSpansOrderingComposer
    extends Composer<_$MemoryDatabase, EmbeddingSpans> {
  $EmbeddingSpansOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get generationId => $composableBuilder(
    column: $table.generationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sourceId => $composableBuilder(
    column: $table.sourceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get ordinal => $composableBuilder(
    column: $table.ordinal,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get part => $composableBuilder(
    column: $table.part,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get startUtf16 => $composableBuilder(
    column: $table.startUtf16,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get endUtf16 => $composableBuilder(
    column: $table.endUtf16,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get textHash => $composableBuilder(
    column: $table.textHash,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get preparedHash => $composableBuilder(
    column: $table.preparedHash,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get tokenCount => $composableBuilder(
    column: $table.tokenCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get vector => $composableBuilder(
    column: $table.vector,
    builder: (column) => ColumnOrderings(column),
  );
}

class $EmbeddingSpansAnnotationComposer
    extends Composer<_$MemoryDatabase, EmbeddingSpans> {
  $EmbeddingSpansAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get generationId => $composableBuilder(
    column: $table.generationId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get sourceId =>
      $composableBuilder(column: $table.sourceId, builder: (column) => column);

  GeneratedColumn<int> get ordinal =>
      $composableBuilder(column: $table.ordinal, builder: (column) => column);

  GeneratedColumn<int> get part =>
      $composableBuilder(column: $table.part, builder: (column) => column);

  GeneratedColumn<int> get startUtf16 => $composableBuilder(
    column: $table.startUtf16,
    builder: (column) => column,
  );

  GeneratedColumn<int> get endUtf16 =>
      $composableBuilder(column: $table.endUtf16, builder: (column) => column);

  GeneratedColumn<String> get textHash =>
      $composableBuilder(column: $table.textHash, builder: (column) => column);

  GeneratedColumn<String> get preparedHash => $composableBuilder(
    column: $table.preparedHash,
    builder: (column) => column,
  );

  GeneratedColumn<int> get tokenCount => $composableBuilder(
    column: $table.tokenCount,
    builder: (column) => column,
  );

  GeneratedColumn<String> get vector =>
      $composableBuilder(column: $table.vector, builder: (column) => column);
}

class $EmbeddingSpansTableManager
    extends
        RootTableManager<
          _$MemoryDatabase,
          EmbeddingSpans,
          EmbeddingSpan,
          $EmbeddingSpansFilterComposer,
          $EmbeddingSpansOrderingComposer,
          $EmbeddingSpansAnnotationComposer,
          $EmbeddingSpansCreateCompanionBuilder,
          $EmbeddingSpansUpdateCompanionBuilder,
          (
            EmbeddingSpan,
            BaseReferences<_$MemoryDatabase, EmbeddingSpans, EmbeddingSpan>,
          ),
          EmbeddingSpan,
          PrefetchHooks Function()
        > {
  $EmbeddingSpansTableManager(_$MemoryDatabase db, EmbeddingSpans table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $EmbeddingSpansFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $EmbeddingSpansOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $EmbeddingSpansAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> generationId = const Value.absent(),
                Value<String> sourceId = const Value.absent(),
                Value<int> ordinal = const Value.absent(),
                Value<int> part = const Value.absent(),
                Value<int> startUtf16 = const Value.absent(),
                Value<int> endUtf16 = const Value.absent(),
                Value<String> textHash = const Value.absent(),
                Value<String> preparedHash = const Value.absent(),
                Value<int> tokenCount = const Value.absent(),
                Value<String?> vector = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => EmbeddingSpansCompanion(
                generationId: generationId,
                sourceId: sourceId,
                ordinal: ordinal,
                part: part,
                startUtf16: startUtf16,
                endUtf16: endUtf16,
                textHash: textHash,
                preparedHash: preparedHash,
                tokenCount: tokenCount,
                vector: vector,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String generationId,
                required String sourceId,
                required int ordinal,
                required int part,
                required int startUtf16,
                required int endUtf16,
                required String textHash,
                required String preparedHash,
                required int tokenCount,
                Value<String?> vector = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => EmbeddingSpansCompanion.insert(
                generationId: generationId,
                sourceId: sourceId,
                ordinal: ordinal,
                part: part,
                startUtf16: startUtf16,
                endUtf16: endUtf16,
                textHash: textHash,
                preparedHash: preparedHash,
                tokenCount: tokenCount,
                vector: vector,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<EmbeddingSpans, EmbeddingSpan>(table),
                  BaseReferences<
                    _$MemoryDatabase,
                    EmbeddingSpans,
                    EmbeddingSpan
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $EmbeddingSpansProcessedTableManager =
    ProcessedTableManager<
      _$MemoryDatabase,
      EmbeddingSpans,
      EmbeddingSpan,
      $EmbeddingSpansFilterComposer,
      $EmbeddingSpansOrderingComposer,
      $EmbeddingSpansAnnotationComposer,
      $EmbeddingSpansCreateCompanionBuilder,
      $EmbeddingSpansUpdateCompanionBuilder,
      (
        EmbeddingSpan,
        BaseReferences<_$MemoryDatabase, EmbeddingSpans, EmbeddingSpan>,
      ),
      EmbeddingSpan,
      PrefetchHooks Function()
    >;

class $MemoryDatabaseManager {
  final _$MemoryDatabase _db;
  $MemoryDatabaseManager(this._db);
  $StoreMetaTableManager get storeMeta =>
      $StoreMetaTableManager(_db, _db.storeMeta);
  $MeetingRecordsTableManager get meetingRecords =>
      $MeetingRecordsTableManager(_db, _db.meetingRecords);
  $SourceHeadsTableManager get sourceHeads =>
      $SourceHeadsTableManager(_db, _db.sourceHeads);
  $SourceVersionsTableManager get sourceVersions =>
      $SourceVersionsTableManager(_db, _db.sourceVersions);
  $PageHeadsTableManager get pageHeads =>
      $PageHeadsTableManager(_db, _db.pageHeads);
  $PageVersionsTableManager get pageVersions =>
      $PageVersionsTableManager(_db, _db.pageVersions);
  $SourceDependenciesTableManager get sourceDependencies =>
      $SourceDependenciesTableManager(_db, _db.sourceDependencies);
  $OperationReceiptsTableManager get operationReceipts =>
      $OperationReceiptsTableManager(_db, _db.operationReceipts);
  $OutboxJobsTableManager get outboxJobs =>
      $OutboxJobsTableManager(_db, _db.outboxJobs);
  $LifecycleEventsTableManager get lifecycleEvents =>
      $LifecycleEventsTableManager(_db, _db.lifecycleEvents);
  $EmbeddingProfilesTableManager get embeddingProfiles =>
      $EmbeddingProfilesTableManager(_db, _db.embeddingProfiles);
  $EmbeddingGenerationsTableManager get embeddingGenerations =>
      $EmbeddingGenerationsTableManager(_db, _db.embeddingGenerations);
  $EmbeddingVectorsTableManager get embeddingVectors =>
      $EmbeddingVectorsTableManager(_db, _db.embeddingVectors);
  $EmbeddingActiveTableManager get embeddingActive =>
      $EmbeddingActiveTableManager(_db, _db.embeddingActive);
  $SynthesisStateTableManager get synthesisState =>
      $SynthesisStateTableManager(_db, _db.synthesisState);
  $SynthesisProgressTableManager get synthesisProgress =>
      $SynthesisProgressTableManager(_db, _db.synthesisProgress);
  $SynthesisStageAdmissionsTableManager get synthesisStageAdmissions =>
      $SynthesisStageAdmissionsTableManager(_db, _db.synthesisStageAdmissions);
  $ArchiveIdentityTableManager get archiveIdentity =>
      $ArchiveIdentityTableManager(_db, _db.archiveIdentity);
  $MeetingSpeakerNamesTableManager get meetingSpeakerNames =>
      $MeetingSpeakerNamesTableManager(_db, _db.meetingSpeakerNames);
  $RetrievalChunksTableManager get retrievalChunks =>
      $RetrievalChunksTableManager(_db, _db.retrievalChunks);
  $RetrievalFtsTableManager get retrievalFts =>
      $RetrievalFtsTableManager(_db, _db.retrievalFts);
  $DerivedIndexesTableManager get derivedIndexes =>
      $DerivedIndexesTableManager(_db, _db.derivedIndexes);
  $DerivedIndexSkipsTableManager get derivedIndexSkips =>
      $DerivedIndexSkipsTableManager(_db, _db.derivedIndexSkips);
  $EmbeddingPlansTableManager get embeddingPlans =>
      $EmbeddingPlansTableManager(_db, _db.embeddingPlans);
  $EmbeddingSpansTableManager get embeddingSpans =>
      $EmbeddingSpansTableManager(_db, _db.embeddingSpans);
}
