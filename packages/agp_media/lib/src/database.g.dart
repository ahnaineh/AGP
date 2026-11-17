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

abstract class _$MediaDatabase extends GeneratedDatabase {
  _$MediaDatabase(QueryExecutor e) : super(e);
  $MediaDatabaseManager get managers => $MediaDatabaseManager(this);
  late final Assets assets = Assets(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [assets];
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

class $MediaDatabaseManager {
  final _$MediaDatabase _db;
  $MediaDatabaseManager(this._db);
  $AssetsTableManager get assets => $AssetsTableManager(_db, _db.assets);
}
