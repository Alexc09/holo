// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// ignore_for_file: type=lint
class $RecordingsTable extends Recordings
    with TableInfo<$RecordingsTable, Recording> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RecordingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _folderMeta = const VerificationMeta('folder');
  @override
  late final GeneratedColumn<String> folder = GeneratedColumn<String>(
    'folder',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('Default'),
  );
  static const VerificationMeta _audioFilePathMeta = const VerificationMeta(
    'audioFilePath',
  );
  @override
  late final GeneratedColumn<String> audioFilePath = GeneratedColumn<String>(
    'audio_file_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _durationMsMeta = const VerificationMeta(
    'durationMs',
  );
  @override
  late final GeneratedColumn<int> durationMs = GeneratedColumn<int>(
    'duration_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _fileSizeMeta = const VerificationMeta(
    'fileSize',
  );
  @override
  late final GeneratedColumn<int> fileSize = GeneratedColumn<int>(
    'file_size',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _isTranscribedMeta = const VerificationMeta(
    'isTranscribed',
  );
  @override
  late final GeneratedColumn<bool> isTranscribed = GeneratedColumn<bool>(
    'is_transcribed',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("is_transcribed" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  late final GeneratedColumnWithTypeConverter<JobStatus, String> jobStatus =
      GeneratedColumn<String>(
        'job_status',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
        defaultValue: const Constant('idle'),
      ).withConverter<JobStatus>($RecordingsTable.$converterjobStatus);
  static const VerificationMeta _jobProgressMeta = const VerificationMeta(
    'jobProgress',
  );
  @override
  late final GeneratedColumn<double> jobProgress = GeneratedColumn<double>(
    'job_progress',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _jobErrorMeta = const VerificationMeta(
    'jobError',
  );
  @override
  late final GeneratedColumn<String> jobError = GeneratedColumn<String>(
    'job_error',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _jobErrorAtMeta = const VerificationMeta(
    'jobErrorAt',
  );
  @override
  late final GeneratedColumn<DateTime> jobErrorAt = GeneratedColumn<DateTime>(
    'job_error_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _voicePickMeta = const VerificationMeta(
    'voicePick',
  );
  @override
  late final GeneratedColumn<String> voicePick = GeneratedColumn<String>(
    'voice_pick',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    title,
    folder,
    audioFilePath,
    durationMs,
    fileSize,
    isTranscribed,
    createdAt,
    jobStatus,
    jobProgress,
    jobError,
    jobErrorAt,
    voicePick,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'recordings';
  @override
  VerificationContext validateIntegrity(
    Insertable<Recording> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('folder')) {
      context.handle(
        _folderMeta,
        folder.isAcceptableOrUnknown(data['folder']!, _folderMeta),
      );
    }
    if (data.containsKey('audio_file_path')) {
      context.handle(
        _audioFilePathMeta,
        audioFilePath.isAcceptableOrUnknown(
          data['audio_file_path']!,
          _audioFilePathMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_audioFilePathMeta);
    }
    if (data.containsKey('duration_ms')) {
      context.handle(
        _durationMsMeta,
        durationMs.isAcceptableOrUnknown(data['duration_ms']!, _durationMsMeta),
      );
    }
    if (data.containsKey('file_size')) {
      context.handle(
        _fileSizeMeta,
        fileSize.isAcceptableOrUnknown(data['file_size']!, _fileSizeMeta),
      );
    }
    if (data.containsKey('is_transcribed')) {
      context.handle(
        _isTranscribedMeta,
        isTranscribed.isAcceptableOrUnknown(
          data['is_transcribed']!,
          _isTranscribedMeta,
        ),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    if (data.containsKey('job_progress')) {
      context.handle(
        _jobProgressMeta,
        jobProgress.isAcceptableOrUnknown(
          data['job_progress']!,
          _jobProgressMeta,
        ),
      );
    }
    if (data.containsKey('job_error')) {
      context.handle(
        _jobErrorMeta,
        jobError.isAcceptableOrUnknown(data['job_error']!, _jobErrorMeta),
      );
    }
    if (data.containsKey('job_error_at')) {
      context.handle(
        _jobErrorAtMeta,
        jobErrorAt.isAcceptableOrUnknown(
          data['job_error_at']!,
          _jobErrorAtMeta,
        ),
      );
    }
    if (data.containsKey('voice_pick')) {
      context.handle(
        _voicePickMeta,
        voicePick.isAcceptableOrUnknown(data['voice_pick']!, _voicePickMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Recording map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Recording(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      folder: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}folder'],
      )!,
      audioFilePath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}audio_file_path'],
      )!,
      durationMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_ms'],
      )!,
      fileSize: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}file_size'],
      )!,
      isTranscribed: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}is_transcribed'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      jobStatus: $RecordingsTable.$converterjobStatus.fromSql(
        attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}job_status'],
        )!,
      ),
      jobProgress: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}job_progress'],
      ),
      jobError: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}job_error'],
      ),
      jobErrorAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}job_error_at'],
      ),
      voicePick: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}voice_pick'],
      ),
    );
  }

  @override
  $RecordingsTable createAlias(String alias) {
    return $RecordingsTable(attachedDatabase, alias);
  }

  static JsonTypeConverter2<JobStatus, String, String> $converterjobStatus =
      const EnumNameConverter<JobStatus>(JobStatus.values);
}

class Recording extends DataClass implements Insertable<Recording> {
  final String id;
  final String title;
  final String folder;
  final String audioFilePath;
  final int durationMs;
  final int fileSize;
  final bool isTranscribed;
  final DateTime createdAt;
  final JobStatus jobStatus;
  final double? jobProgress;
  final String? jobError;
  final DateTime? jobErrorAt;

  /// JSON list of the voice-profile ids picked for this recording's last
  /// transcription (`VoicePick`); null = never picked.
  final String? voicePick;
  const Recording({
    required this.id,
    required this.title,
    required this.folder,
    required this.audioFilePath,
    required this.durationMs,
    required this.fileSize,
    required this.isTranscribed,
    required this.createdAt,
    required this.jobStatus,
    this.jobProgress,
    this.jobError,
    this.jobErrorAt,
    this.voicePick,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['title'] = Variable<String>(title);
    map['folder'] = Variable<String>(folder);
    map['audio_file_path'] = Variable<String>(audioFilePath);
    map['duration_ms'] = Variable<int>(durationMs);
    map['file_size'] = Variable<int>(fileSize);
    map['is_transcribed'] = Variable<bool>(isTranscribed);
    map['created_at'] = Variable<DateTime>(createdAt);
    {
      map['job_status'] = Variable<String>(
        $RecordingsTable.$converterjobStatus.toSql(jobStatus),
      );
    }
    if (!nullToAbsent || jobProgress != null) {
      map['job_progress'] = Variable<double>(jobProgress);
    }
    if (!nullToAbsent || jobError != null) {
      map['job_error'] = Variable<String>(jobError);
    }
    if (!nullToAbsent || jobErrorAt != null) {
      map['job_error_at'] = Variable<DateTime>(jobErrorAt);
    }
    if (!nullToAbsent || voicePick != null) {
      map['voice_pick'] = Variable<String>(voicePick);
    }
    return map;
  }

  RecordingsCompanion toCompanion(bool nullToAbsent) {
    return RecordingsCompanion(
      id: Value(id),
      title: Value(title),
      folder: Value(folder),
      audioFilePath: Value(audioFilePath),
      durationMs: Value(durationMs),
      fileSize: Value(fileSize),
      isTranscribed: Value(isTranscribed),
      createdAt: Value(createdAt),
      jobStatus: Value(jobStatus),
      jobProgress: jobProgress == null && nullToAbsent
          ? const Value.absent()
          : Value(jobProgress),
      jobError: jobError == null && nullToAbsent
          ? const Value.absent()
          : Value(jobError),
      jobErrorAt: jobErrorAt == null && nullToAbsent
          ? const Value.absent()
          : Value(jobErrorAt),
      voicePick: voicePick == null && nullToAbsent
          ? const Value.absent()
          : Value(voicePick),
    );
  }

  factory Recording.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Recording(
      id: serializer.fromJson<String>(json['id']),
      title: serializer.fromJson<String>(json['title']),
      folder: serializer.fromJson<String>(json['folder']),
      audioFilePath: serializer.fromJson<String>(json['audioFilePath']),
      durationMs: serializer.fromJson<int>(json['durationMs']),
      fileSize: serializer.fromJson<int>(json['fileSize']),
      isTranscribed: serializer.fromJson<bool>(json['isTranscribed']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      jobStatus: $RecordingsTable.$converterjobStatus.fromJson(
        serializer.fromJson<String>(json['jobStatus']),
      ),
      jobProgress: serializer.fromJson<double?>(json['jobProgress']),
      jobError: serializer.fromJson<String?>(json['jobError']),
      jobErrorAt: serializer.fromJson<DateTime?>(json['jobErrorAt']),
      voicePick: serializer.fromJson<String?>(json['voicePick']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'title': serializer.toJson<String>(title),
      'folder': serializer.toJson<String>(folder),
      'audioFilePath': serializer.toJson<String>(audioFilePath),
      'durationMs': serializer.toJson<int>(durationMs),
      'fileSize': serializer.toJson<int>(fileSize),
      'isTranscribed': serializer.toJson<bool>(isTranscribed),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'jobStatus': serializer.toJson<String>(
        $RecordingsTable.$converterjobStatus.toJson(jobStatus),
      ),
      'jobProgress': serializer.toJson<double?>(jobProgress),
      'jobError': serializer.toJson<String?>(jobError),
      'jobErrorAt': serializer.toJson<DateTime?>(jobErrorAt),
      'voicePick': serializer.toJson<String?>(voicePick),
    };
  }

  Recording copyWith({
    String? id,
    String? title,
    String? folder,
    String? audioFilePath,
    int? durationMs,
    int? fileSize,
    bool? isTranscribed,
    DateTime? createdAt,
    JobStatus? jobStatus,
    Value<double?> jobProgress = const Value.absent(),
    Value<String?> jobError = const Value.absent(),
    Value<DateTime?> jobErrorAt = const Value.absent(),
    Value<String?> voicePick = const Value.absent(),
  }) => Recording(
    id: id ?? this.id,
    title: title ?? this.title,
    folder: folder ?? this.folder,
    audioFilePath: audioFilePath ?? this.audioFilePath,
    durationMs: durationMs ?? this.durationMs,
    fileSize: fileSize ?? this.fileSize,
    isTranscribed: isTranscribed ?? this.isTranscribed,
    createdAt: createdAt ?? this.createdAt,
    jobStatus: jobStatus ?? this.jobStatus,
    jobProgress: jobProgress.present ? jobProgress.value : this.jobProgress,
    jobError: jobError.present ? jobError.value : this.jobError,
    jobErrorAt: jobErrorAt.present ? jobErrorAt.value : this.jobErrorAt,
    voicePick: voicePick.present ? voicePick.value : this.voicePick,
  );
  Recording copyWithCompanion(RecordingsCompanion data) {
    return Recording(
      id: data.id.present ? data.id.value : this.id,
      title: data.title.present ? data.title.value : this.title,
      folder: data.folder.present ? data.folder.value : this.folder,
      audioFilePath: data.audioFilePath.present
          ? data.audioFilePath.value
          : this.audioFilePath,
      durationMs: data.durationMs.present
          ? data.durationMs.value
          : this.durationMs,
      fileSize: data.fileSize.present ? data.fileSize.value : this.fileSize,
      isTranscribed: data.isTranscribed.present
          ? data.isTranscribed.value
          : this.isTranscribed,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      jobStatus: data.jobStatus.present ? data.jobStatus.value : this.jobStatus,
      jobProgress: data.jobProgress.present
          ? data.jobProgress.value
          : this.jobProgress,
      jobError: data.jobError.present ? data.jobError.value : this.jobError,
      jobErrorAt: data.jobErrorAt.present
          ? data.jobErrorAt.value
          : this.jobErrorAt,
      voicePick: data.voicePick.present ? data.voicePick.value : this.voicePick,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Recording(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('folder: $folder, ')
          ..write('audioFilePath: $audioFilePath, ')
          ..write('durationMs: $durationMs, ')
          ..write('fileSize: $fileSize, ')
          ..write('isTranscribed: $isTranscribed, ')
          ..write('createdAt: $createdAt, ')
          ..write('jobStatus: $jobStatus, ')
          ..write('jobProgress: $jobProgress, ')
          ..write('jobError: $jobError, ')
          ..write('jobErrorAt: $jobErrorAt, ')
          ..write('voicePick: $voicePick')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    title,
    folder,
    audioFilePath,
    durationMs,
    fileSize,
    isTranscribed,
    createdAt,
    jobStatus,
    jobProgress,
    jobError,
    jobErrorAt,
    voicePick,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Recording &&
          other.id == this.id &&
          other.title == this.title &&
          other.folder == this.folder &&
          other.audioFilePath == this.audioFilePath &&
          other.durationMs == this.durationMs &&
          other.fileSize == this.fileSize &&
          other.isTranscribed == this.isTranscribed &&
          other.createdAt == this.createdAt &&
          other.jobStatus == this.jobStatus &&
          other.jobProgress == this.jobProgress &&
          other.jobError == this.jobError &&
          other.jobErrorAt == this.jobErrorAt &&
          other.voicePick == this.voicePick);
}

class RecordingsCompanion extends UpdateCompanion<Recording> {
  final Value<String> id;
  final Value<String> title;
  final Value<String> folder;
  final Value<String> audioFilePath;
  final Value<int> durationMs;
  final Value<int> fileSize;
  final Value<bool> isTranscribed;
  final Value<DateTime> createdAt;
  final Value<JobStatus> jobStatus;
  final Value<double?> jobProgress;
  final Value<String?> jobError;
  final Value<DateTime?> jobErrorAt;
  final Value<String?> voicePick;
  final Value<int> rowid;
  const RecordingsCompanion({
    this.id = const Value.absent(),
    this.title = const Value.absent(),
    this.folder = const Value.absent(),
    this.audioFilePath = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.fileSize = const Value.absent(),
    this.isTranscribed = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.jobStatus = const Value.absent(),
    this.jobProgress = const Value.absent(),
    this.jobError = const Value.absent(),
    this.jobErrorAt = const Value.absent(),
    this.voicePick = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RecordingsCompanion.insert({
    required String id,
    required String title,
    this.folder = const Value.absent(),
    required String audioFilePath,
    this.durationMs = const Value.absent(),
    this.fileSize = const Value.absent(),
    this.isTranscribed = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.jobStatus = const Value.absent(),
    this.jobProgress = const Value.absent(),
    this.jobError = const Value.absent(),
    this.jobErrorAt = const Value.absent(),
    this.voicePick = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       title = Value(title),
       audioFilePath = Value(audioFilePath);
  static Insertable<Recording> custom({
    Expression<String>? id,
    Expression<String>? title,
    Expression<String>? folder,
    Expression<String>? audioFilePath,
    Expression<int>? durationMs,
    Expression<int>? fileSize,
    Expression<bool>? isTranscribed,
    Expression<DateTime>? createdAt,
    Expression<String>? jobStatus,
    Expression<double>? jobProgress,
    Expression<String>? jobError,
    Expression<DateTime>? jobErrorAt,
    Expression<String>? voicePick,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (title != null) 'title': title,
      if (folder != null) 'folder': folder,
      if (audioFilePath != null) 'audio_file_path': audioFilePath,
      if (durationMs != null) 'duration_ms': durationMs,
      if (fileSize != null) 'file_size': fileSize,
      if (isTranscribed != null) 'is_transcribed': isTranscribed,
      if (createdAt != null) 'created_at': createdAt,
      if (jobStatus != null) 'job_status': jobStatus,
      if (jobProgress != null) 'job_progress': jobProgress,
      if (jobError != null) 'job_error': jobError,
      if (jobErrorAt != null) 'job_error_at': jobErrorAt,
      if (voicePick != null) 'voice_pick': voicePick,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RecordingsCompanion copyWith({
    Value<String>? id,
    Value<String>? title,
    Value<String>? folder,
    Value<String>? audioFilePath,
    Value<int>? durationMs,
    Value<int>? fileSize,
    Value<bool>? isTranscribed,
    Value<DateTime>? createdAt,
    Value<JobStatus>? jobStatus,
    Value<double?>? jobProgress,
    Value<String?>? jobError,
    Value<DateTime?>? jobErrorAt,
    Value<String?>? voicePick,
    Value<int>? rowid,
  }) {
    return RecordingsCompanion(
      id: id ?? this.id,
      title: title ?? this.title,
      folder: folder ?? this.folder,
      audioFilePath: audioFilePath ?? this.audioFilePath,
      durationMs: durationMs ?? this.durationMs,
      fileSize: fileSize ?? this.fileSize,
      isTranscribed: isTranscribed ?? this.isTranscribed,
      createdAt: createdAt ?? this.createdAt,
      jobStatus: jobStatus ?? this.jobStatus,
      jobProgress: jobProgress ?? this.jobProgress,
      jobError: jobError ?? this.jobError,
      jobErrorAt: jobErrorAt ?? this.jobErrorAt,
      voicePick: voicePick ?? this.voicePick,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (folder.present) {
      map['folder'] = Variable<String>(folder.value);
    }
    if (audioFilePath.present) {
      map['audio_file_path'] = Variable<String>(audioFilePath.value);
    }
    if (durationMs.present) {
      map['duration_ms'] = Variable<int>(durationMs.value);
    }
    if (fileSize.present) {
      map['file_size'] = Variable<int>(fileSize.value);
    }
    if (isTranscribed.present) {
      map['is_transcribed'] = Variable<bool>(isTranscribed.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (jobStatus.present) {
      map['job_status'] = Variable<String>(
        $RecordingsTable.$converterjobStatus.toSql(jobStatus.value),
      );
    }
    if (jobProgress.present) {
      map['job_progress'] = Variable<double>(jobProgress.value);
    }
    if (jobError.present) {
      map['job_error'] = Variable<String>(jobError.value);
    }
    if (jobErrorAt.present) {
      map['job_error_at'] = Variable<DateTime>(jobErrorAt.value);
    }
    if (voicePick.present) {
      map['voice_pick'] = Variable<String>(voicePick.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RecordingsCompanion(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('folder: $folder, ')
          ..write('audioFilePath: $audioFilePath, ')
          ..write('durationMs: $durationMs, ')
          ..write('fileSize: $fileSize, ')
          ..write('isTranscribed: $isTranscribed, ')
          ..write('createdAt: $createdAt, ')
          ..write('jobStatus: $jobStatus, ')
          ..write('jobProgress: $jobProgress, ')
          ..write('jobError: $jobError, ')
          ..write('jobErrorAt: $jobErrorAt, ')
          ..write('voicePick: $voicePick, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $TranscriptsTable extends Transcripts
    with TableInfo<$TranscriptsTable, Transcript> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TranscriptsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _recordingIdMeta = const VerificationMeta(
    'recordingId',
  );
  @override
  late final GeneratedColumn<String> recordingId = GeneratedColumn<String>(
    'recording_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _fullTextMeta = const VerificationMeta(
    'fullText',
  );
  @override
  late final GeneratedColumn<String> fullText = GeneratedColumn<String>(
    'full_text',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _summaryMeta = const VerificationMeta(
    'summary',
  );
  @override
  late final GeneratedColumn<String> summary = GeneratedColumn<String>(
    'summary',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _summaryModelMeta = const VerificationMeta(
    'summaryModel',
  );
  @override
  late final GeneratedColumn<String> summaryModel = GeneratedColumn<String>(
    'summary_model',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  static const VerificationMeta _summaryJsonMeta = const VerificationMeta(
    'summaryJson',
  );
  @override
  late final GeneratedColumn<String> summaryJson = GeneratedColumn<String>(
    'summary_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _summaryAtMeta = const VerificationMeta(
    'summaryAt',
  );
  @override
  late final GeneratedColumn<DateTime> summaryAt = GeneratedColumn<DateTime>(
    'summary_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _summaryPresetMeta = const VerificationMeta(
    'summaryPreset',
  );
  @override
  late final GeneratedColumn<String> summaryPreset = GeneratedColumn<String>(
    'summary_preset',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _summaryPromptMeta = const VerificationMeta(
    'summaryPrompt',
  );
  @override
  late final GeneratedColumn<String> summaryPrompt = GeneratedColumn<String>(
    'summary_prompt',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  late final GeneratedColumnWithTypeConverter<SummaryStatus, String>
  summaryStatus = GeneratedColumn<String>(
    'summary_status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('idle'),
  ).withConverter<SummaryStatus>($TranscriptsTable.$convertersummaryStatus);
  static const VerificationMeta _summaryErrorMeta = const VerificationMeta(
    'summaryError',
  );
  @override
  late final GeneratedColumn<String> summaryError = GeneratedColumn<String>(
    'summary_error',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _summaryErrorAtMeta = const VerificationMeta(
    'summaryErrorAt',
  );
  @override
  late final GeneratedColumn<DateTime> summaryErrorAt =
      GeneratedColumn<DateTime>(
        'summary_error_at',
        aliasedName,
        true,
        type: DriftSqlType.dateTime,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _summaryErrorModelMeta = const VerificationMeta(
    'summaryErrorModel',
  );
  @override
  late final GeneratedColumn<String> summaryErrorModel =
      GeneratedColumn<String>(
        'summary_error_model',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _speakerLinksMeta = const VerificationMeta(
    'speakerLinks',
  );
  @override
  late final GeneratedColumn<String> speakerLinks = GeneratedColumn<String>(
    'speaker_links',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _gistMeta = const VerificationMeta('gist');
  @override
  late final GeneratedColumn<String> gist = GeneratedColumn<String>(
    'gist',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _voiceMatchesMeta = const VerificationMeta(
    'voiceMatches',
  );
  @override
  late final GeneratedColumn<String> voiceMatches = GeneratedColumn<String>(
    'voice_matches',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _summaryTranscriptIdMeta =
      const VerificationMeta('summaryTranscriptId');
  @override
  late final GeneratedColumn<String> summaryTranscriptId =
      GeneratedColumn<String>(
        'summary_transcript_id',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    recordingId,
    fullText,
    summary,
    summaryModel,
    createdAt,
    summaryJson,
    summaryAt,
    summaryPreset,
    summaryPrompt,
    summaryStatus,
    summaryError,
    summaryErrorAt,
    summaryErrorModel,
    speakerLinks,
    gist,
    voiceMatches,
    summaryTranscriptId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'transcripts';
  @override
  VerificationContext validateIntegrity(
    Insertable<Transcript> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('recording_id')) {
      context.handle(
        _recordingIdMeta,
        recordingId.isAcceptableOrUnknown(
          data['recording_id']!,
          _recordingIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_recordingIdMeta);
    }
    if (data.containsKey('full_text')) {
      context.handle(
        _fullTextMeta,
        fullText.isAcceptableOrUnknown(data['full_text']!, _fullTextMeta),
      );
    } else if (isInserting) {
      context.missing(_fullTextMeta);
    }
    if (data.containsKey('summary')) {
      context.handle(
        _summaryMeta,
        summary.isAcceptableOrUnknown(data['summary']!, _summaryMeta),
      );
    }
    if (data.containsKey('summary_model')) {
      context.handle(
        _summaryModelMeta,
        summaryModel.isAcceptableOrUnknown(
          data['summary_model']!,
          _summaryModelMeta,
        ),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    if (data.containsKey('summary_json')) {
      context.handle(
        _summaryJsonMeta,
        summaryJson.isAcceptableOrUnknown(
          data['summary_json']!,
          _summaryJsonMeta,
        ),
      );
    }
    if (data.containsKey('summary_at')) {
      context.handle(
        _summaryAtMeta,
        summaryAt.isAcceptableOrUnknown(data['summary_at']!, _summaryAtMeta),
      );
    }
    if (data.containsKey('summary_preset')) {
      context.handle(
        _summaryPresetMeta,
        summaryPreset.isAcceptableOrUnknown(
          data['summary_preset']!,
          _summaryPresetMeta,
        ),
      );
    }
    if (data.containsKey('summary_prompt')) {
      context.handle(
        _summaryPromptMeta,
        summaryPrompt.isAcceptableOrUnknown(
          data['summary_prompt']!,
          _summaryPromptMeta,
        ),
      );
    }
    if (data.containsKey('summary_error')) {
      context.handle(
        _summaryErrorMeta,
        summaryError.isAcceptableOrUnknown(
          data['summary_error']!,
          _summaryErrorMeta,
        ),
      );
    }
    if (data.containsKey('summary_error_at')) {
      context.handle(
        _summaryErrorAtMeta,
        summaryErrorAt.isAcceptableOrUnknown(
          data['summary_error_at']!,
          _summaryErrorAtMeta,
        ),
      );
    }
    if (data.containsKey('summary_error_model')) {
      context.handle(
        _summaryErrorModelMeta,
        summaryErrorModel.isAcceptableOrUnknown(
          data['summary_error_model']!,
          _summaryErrorModelMeta,
        ),
      );
    }
    if (data.containsKey('speaker_links')) {
      context.handle(
        _speakerLinksMeta,
        speakerLinks.isAcceptableOrUnknown(
          data['speaker_links']!,
          _speakerLinksMeta,
        ),
      );
    }
    if (data.containsKey('gist')) {
      context.handle(
        _gistMeta,
        gist.isAcceptableOrUnknown(data['gist']!, _gistMeta),
      );
    }
    if (data.containsKey('voice_matches')) {
      context.handle(
        _voiceMatchesMeta,
        voiceMatches.isAcceptableOrUnknown(
          data['voice_matches']!,
          _voiceMatchesMeta,
        ),
      );
    }
    if (data.containsKey('summary_transcript_id')) {
      context.handle(
        _summaryTranscriptIdMeta,
        summaryTranscriptId.isAcceptableOrUnknown(
          data['summary_transcript_id']!,
          _summaryTranscriptIdMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Transcript map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Transcript(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      recordingId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}recording_id'],
      )!,
      fullText: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}full_text'],
      )!,
      summary: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}summary'],
      ),
      summaryModel: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}summary_model'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      summaryJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}summary_json'],
      ),
      summaryAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}summary_at'],
      ),
      summaryPreset: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}summary_preset'],
      ),
      summaryPrompt: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}summary_prompt'],
      ),
      summaryStatus: $TranscriptsTable.$convertersummaryStatus.fromSql(
        attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}summary_status'],
        )!,
      ),
      summaryError: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}summary_error'],
      ),
      summaryErrorAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}summary_error_at'],
      ),
      summaryErrorModel: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}summary_error_model'],
      ),
      speakerLinks: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}speaker_links'],
      ),
      gist: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}gist'],
      ),
      voiceMatches: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}voice_matches'],
      ),
      summaryTranscriptId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}summary_transcript_id'],
      ),
    );
  }

  @override
  $TranscriptsTable createAlias(String alias) {
    return $TranscriptsTable(attachedDatabase, alias);
  }

  static JsonTypeConverter2<SummaryStatus, String, String>
  $convertersummaryStatus = const EnumNameConverter<SummaryStatus>(
    SummaryStatus.values,
  );
}

class Transcript extends DataClass implements Insertable<Transcript> {
  final String id;
  final String recordingId;
  final String fullText;
  final String? summary;
  final String? summaryModel;
  final DateTime createdAt;
  final String? summaryJson;
  final DateTime? summaryAt;
  final String? summaryPreset;
  final String? summaryPrompt;
  final SummaryStatus summaryStatus;
  final String? summaryError;
  final DateTime? summaryErrorAt;
  final String? summaryErrorModel;

  /// `SpeakerLinks` JSON (shape owned by D3's speaker_linker.dart); stored and
  /// returned as an opaque string.
  final String? speakerLinks;

  /// One line on what the recording is about, written by the auto-tag call
  /// (or "Prepare older recordings"). Ask across recordings reads it when the
  /// recording has no summary.
  final String? gist;

  /// `VoiceMatches` JSON: which speakers were named from voice profiles.
  final String? voiceMatches;

  /// The transcript the summary was made from when it isn't this one:
  /// Transcribe again › Transcribe only kept it (user decision, 2026-11-22),
  /// and the Summary tab says so. Null: made from this transcript, like a
  /// chat row's null transcript id. A new summary sets it back to null.
  final String? summaryTranscriptId;
  const Transcript({
    required this.id,
    required this.recordingId,
    required this.fullText,
    this.summary,
    this.summaryModel,
    required this.createdAt,
    this.summaryJson,
    this.summaryAt,
    this.summaryPreset,
    this.summaryPrompt,
    required this.summaryStatus,
    this.summaryError,
    this.summaryErrorAt,
    this.summaryErrorModel,
    this.speakerLinks,
    this.gist,
    this.voiceMatches,
    this.summaryTranscriptId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['recording_id'] = Variable<String>(recordingId);
    map['full_text'] = Variable<String>(fullText);
    if (!nullToAbsent || summary != null) {
      map['summary'] = Variable<String>(summary);
    }
    if (!nullToAbsent || summaryModel != null) {
      map['summary_model'] = Variable<String>(summaryModel);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    if (!nullToAbsent || summaryJson != null) {
      map['summary_json'] = Variable<String>(summaryJson);
    }
    if (!nullToAbsent || summaryAt != null) {
      map['summary_at'] = Variable<DateTime>(summaryAt);
    }
    if (!nullToAbsent || summaryPreset != null) {
      map['summary_preset'] = Variable<String>(summaryPreset);
    }
    if (!nullToAbsent || summaryPrompt != null) {
      map['summary_prompt'] = Variable<String>(summaryPrompt);
    }
    {
      map['summary_status'] = Variable<String>(
        $TranscriptsTable.$convertersummaryStatus.toSql(summaryStatus),
      );
    }
    if (!nullToAbsent || summaryError != null) {
      map['summary_error'] = Variable<String>(summaryError);
    }
    if (!nullToAbsent || summaryErrorAt != null) {
      map['summary_error_at'] = Variable<DateTime>(summaryErrorAt);
    }
    if (!nullToAbsent || summaryErrorModel != null) {
      map['summary_error_model'] = Variable<String>(summaryErrorModel);
    }
    if (!nullToAbsent || speakerLinks != null) {
      map['speaker_links'] = Variable<String>(speakerLinks);
    }
    if (!nullToAbsent || gist != null) {
      map['gist'] = Variable<String>(gist);
    }
    if (!nullToAbsent || voiceMatches != null) {
      map['voice_matches'] = Variable<String>(voiceMatches);
    }
    if (!nullToAbsent || summaryTranscriptId != null) {
      map['summary_transcript_id'] = Variable<String>(summaryTranscriptId);
    }
    return map;
  }

  TranscriptsCompanion toCompanion(bool nullToAbsent) {
    return TranscriptsCompanion(
      id: Value(id),
      recordingId: Value(recordingId),
      fullText: Value(fullText),
      summary: summary == null && nullToAbsent
          ? const Value.absent()
          : Value(summary),
      summaryModel: summaryModel == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryModel),
      createdAt: Value(createdAt),
      summaryJson: summaryJson == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryJson),
      summaryAt: summaryAt == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryAt),
      summaryPreset: summaryPreset == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryPreset),
      summaryPrompt: summaryPrompt == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryPrompt),
      summaryStatus: Value(summaryStatus),
      summaryError: summaryError == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryError),
      summaryErrorAt: summaryErrorAt == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryErrorAt),
      summaryErrorModel: summaryErrorModel == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryErrorModel),
      speakerLinks: speakerLinks == null && nullToAbsent
          ? const Value.absent()
          : Value(speakerLinks),
      gist: gist == null && nullToAbsent ? const Value.absent() : Value(gist),
      voiceMatches: voiceMatches == null && nullToAbsent
          ? const Value.absent()
          : Value(voiceMatches),
      summaryTranscriptId: summaryTranscriptId == null && nullToAbsent
          ? const Value.absent()
          : Value(summaryTranscriptId),
    );
  }

  factory Transcript.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Transcript(
      id: serializer.fromJson<String>(json['id']),
      recordingId: serializer.fromJson<String>(json['recordingId']),
      fullText: serializer.fromJson<String>(json['fullText']),
      summary: serializer.fromJson<String?>(json['summary']),
      summaryModel: serializer.fromJson<String?>(json['summaryModel']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      summaryJson: serializer.fromJson<String?>(json['summaryJson']),
      summaryAt: serializer.fromJson<DateTime?>(json['summaryAt']),
      summaryPreset: serializer.fromJson<String?>(json['summaryPreset']),
      summaryPrompt: serializer.fromJson<String?>(json['summaryPrompt']),
      summaryStatus: $TranscriptsTable.$convertersummaryStatus.fromJson(
        serializer.fromJson<String>(json['summaryStatus']),
      ),
      summaryError: serializer.fromJson<String?>(json['summaryError']),
      summaryErrorAt: serializer.fromJson<DateTime?>(json['summaryErrorAt']),
      summaryErrorModel: serializer.fromJson<String?>(
        json['summaryErrorModel'],
      ),
      speakerLinks: serializer.fromJson<String?>(json['speakerLinks']),
      gist: serializer.fromJson<String?>(json['gist']),
      voiceMatches: serializer.fromJson<String?>(json['voiceMatches']),
      summaryTranscriptId: serializer.fromJson<String?>(
        json['summaryTranscriptId'],
      ),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'recordingId': serializer.toJson<String>(recordingId),
      'fullText': serializer.toJson<String>(fullText),
      'summary': serializer.toJson<String?>(summary),
      'summaryModel': serializer.toJson<String?>(summaryModel),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'summaryJson': serializer.toJson<String?>(summaryJson),
      'summaryAt': serializer.toJson<DateTime?>(summaryAt),
      'summaryPreset': serializer.toJson<String?>(summaryPreset),
      'summaryPrompt': serializer.toJson<String?>(summaryPrompt),
      'summaryStatus': serializer.toJson<String>(
        $TranscriptsTable.$convertersummaryStatus.toJson(summaryStatus),
      ),
      'summaryError': serializer.toJson<String?>(summaryError),
      'summaryErrorAt': serializer.toJson<DateTime?>(summaryErrorAt),
      'summaryErrorModel': serializer.toJson<String?>(summaryErrorModel),
      'speakerLinks': serializer.toJson<String?>(speakerLinks),
      'gist': serializer.toJson<String?>(gist),
      'voiceMatches': serializer.toJson<String?>(voiceMatches),
      'summaryTranscriptId': serializer.toJson<String?>(summaryTranscriptId),
    };
  }

  Transcript copyWith({
    String? id,
    String? recordingId,
    String? fullText,
    Value<String?> summary = const Value.absent(),
    Value<String?> summaryModel = const Value.absent(),
    DateTime? createdAt,
    Value<String?> summaryJson = const Value.absent(),
    Value<DateTime?> summaryAt = const Value.absent(),
    Value<String?> summaryPreset = const Value.absent(),
    Value<String?> summaryPrompt = const Value.absent(),
    SummaryStatus? summaryStatus,
    Value<String?> summaryError = const Value.absent(),
    Value<DateTime?> summaryErrorAt = const Value.absent(),
    Value<String?> summaryErrorModel = const Value.absent(),
    Value<String?> speakerLinks = const Value.absent(),
    Value<String?> gist = const Value.absent(),
    Value<String?> voiceMatches = const Value.absent(),
    Value<String?> summaryTranscriptId = const Value.absent(),
  }) => Transcript(
    id: id ?? this.id,
    recordingId: recordingId ?? this.recordingId,
    fullText: fullText ?? this.fullText,
    summary: summary.present ? summary.value : this.summary,
    summaryModel: summaryModel.present ? summaryModel.value : this.summaryModel,
    createdAt: createdAt ?? this.createdAt,
    summaryJson: summaryJson.present ? summaryJson.value : this.summaryJson,
    summaryAt: summaryAt.present ? summaryAt.value : this.summaryAt,
    summaryPreset: summaryPreset.present
        ? summaryPreset.value
        : this.summaryPreset,
    summaryPrompt: summaryPrompt.present
        ? summaryPrompt.value
        : this.summaryPrompt,
    summaryStatus: summaryStatus ?? this.summaryStatus,
    summaryError: summaryError.present ? summaryError.value : this.summaryError,
    summaryErrorAt: summaryErrorAt.present
        ? summaryErrorAt.value
        : this.summaryErrorAt,
    summaryErrorModel: summaryErrorModel.present
        ? summaryErrorModel.value
        : this.summaryErrorModel,
    speakerLinks: speakerLinks.present ? speakerLinks.value : this.speakerLinks,
    gist: gist.present ? gist.value : this.gist,
    voiceMatches: voiceMatches.present ? voiceMatches.value : this.voiceMatches,
    summaryTranscriptId: summaryTranscriptId.present
        ? summaryTranscriptId.value
        : this.summaryTranscriptId,
  );
  Transcript copyWithCompanion(TranscriptsCompanion data) {
    return Transcript(
      id: data.id.present ? data.id.value : this.id,
      recordingId: data.recordingId.present
          ? data.recordingId.value
          : this.recordingId,
      fullText: data.fullText.present ? data.fullText.value : this.fullText,
      summary: data.summary.present ? data.summary.value : this.summary,
      summaryModel: data.summaryModel.present
          ? data.summaryModel.value
          : this.summaryModel,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      summaryJson: data.summaryJson.present
          ? data.summaryJson.value
          : this.summaryJson,
      summaryAt: data.summaryAt.present ? data.summaryAt.value : this.summaryAt,
      summaryPreset: data.summaryPreset.present
          ? data.summaryPreset.value
          : this.summaryPreset,
      summaryPrompt: data.summaryPrompt.present
          ? data.summaryPrompt.value
          : this.summaryPrompt,
      summaryStatus: data.summaryStatus.present
          ? data.summaryStatus.value
          : this.summaryStatus,
      summaryError: data.summaryError.present
          ? data.summaryError.value
          : this.summaryError,
      summaryErrorAt: data.summaryErrorAt.present
          ? data.summaryErrorAt.value
          : this.summaryErrorAt,
      summaryErrorModel: data.summaryErrorModel.present
          ? data.summaryErrorModel.value
          : this.summaryErrorModel,
      speakerLinks: data.speakerLinks.present
          ? data.speakerLinks.value
          : this.speakerLinks,
      gist: data.gist.present ? data.gist.value : this.gist,
      voiceMatches: data.voiceMatches.present
          ? data.voiceMatches.value
          : this.voiceMatches,
      summaryTranscriptId: data.summaryTranscriptId.present
          ? data.summaryTranscriptId.value
          : this.summaryTranscriptId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Transcript(')
          ..write('id: $id, ')
          ..write('recordingId: $recordingId, ')
          ..write('fullText: $fullText, ')
          ..write('summary: $summary, ')
          ..write('summaryModel: $summaryModel, ')
          ..write('createdAt: $createdAt, ')
          ..write('summaryJson: $summaryJson, ')
          ..write('summaryAt: $summaryAt, ')
          ..write('summaryPreset: $summaryPreset, ')
          ..write('summaryPrompt: $summaryPrompt, ')
          ..write('summaryStatus: $summaryStatus, ')
          ..write('summaryError: $summaryError, ')
          ..write('summaryErrorAt: $summaryErrorAt, ')
          ..write('summaryErrorModel: $summaryErrorModel, ')
          ..write('speakerLinks: $speakerLinks, ')
          ..write('gist: $gist, ')
          ..write('voiceMatches: $voiceMatches, ')
          ..write('summaryTranscriptId: $summaryTranscriptId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    recordingId,
    fullText,
    summary,
    summaryModel,
    createdAt,
    summaryJson,
    summaryAt,
    summaryPreset,
    summaryPrompt,
    summaryStatus,
    summaryError,
    summaryErrorAt,
    summaryErrorModel,
    speakerLinks,
    gist,
    voiceMatches,
    summaryTranscriptId,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Transcript &&
          other.id == this.id &&
          other.recordingId == this.recordingId &&
          other.fullText == this.fullText &&
          other.summary == this.summary &&
          other.summaryModel == this.summaryModel &&
          other.createdAt == this.createdAt &&
          other.summaryJson == this.summaryJson &&
          other.summaryAt == this.summaryAt &&
          other.summaryPreset == this.summaryPreset &&
          other.summaryPrompt == this.summaryPrompt &&
          other.summaryStatus == this.summaryStatus &&
          other.summaryError == this.summaryError &&
          other.summaryErrorAt == this.summaryErrorAt &&
          other.summaryErrorModel == this.summaryErrorModel &&
          other.speakerLinks == this.speakerLinks &&
          other.gist == this.gist &&
          other.voiceMatches == this.voiceMatches &&
          other.summaryTranscriptId == this.summaryTranscriptId);
}

class TranscriptsCompanion extends UpdateCompanion<Transcript> {
  final Value<String> id;
  final Value<String> recordingId;
  final Value<String> fullText;
  final Value<String?> summary;
  final Value<String?> summaryModel;
  final Value<DateTime> createdAt;
  final Value<String?> summaryJson;
  final Value<DateTime?> summaryAt;
  final Value<String?> summaryPreset;
  final Value<String?> summaryPrompt;
  final Value<SummaryStatus> summaryStatus;
  final Value<String?> summaryError;
  final Value<DateTime?> summaryErrorAt;
  final Value<String?> summaryErrorModel;
  final Value<String?> speakerLinks;
  final Value<String?> gist;
  final Value<String?> voiceMatches;
  final Value<String?> summaryTranscriptId;
  final Value<int> rowid;
  const TranscriptsCompanion({
    this.id = const Value.absent(),
    this.recordingId = const Value.absent(),
    this.fullText = const Value.absent(),
    this.summary = const Value.absent(),
    this.summaryModel = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.summaryJson = const Value.absent(),
    this.summaryAt = const Value.absent(),
    this.summaryPreset = const Value.absent(),
    this.summaryPrompt = const Value.absent(),
    this.summaryStatus = const Value.absent(),
    this.summaryError = const Value.absent(),
    this.summaryErrorAt = const Value.absent(),
    this.summaryErrorModel = const Value.absent(),
    this.speakerLinks = const Value.absent(),
    this.gist = const Value.absent(),
    this.voiceMatches = const Value.absent(),
    this.summaryTranscriptId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  TranscriptsCompanion.insert({
    required String id,
    required String recordingId,
    required String fullText,
    this.summary = const Value.absent(),
    this.summaryModel = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.summaryJson = const Value.absent(),
    this.summaryAt = const Value.absent(),
    this.summaryPreset = const Value.absent(),
    this.summaryPrompt = const Value.absent(),
    this.summaryStatus = const Value.absent(),
    this.summaryError = const Value.absent(),
    this.summaryErrorAt = const Value.absent(),
    this.summaryErrorModel = const Value.absent(),
    this.speakerLinks = const Value.absent(),
    this.gist = const Value.absent(),
    this.voiceMatches = const Value.absent(),
    this.summaryTranscriptId = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       recordingId = Value(recordingId),
       fullText = Value(fullText);
  static Insertable<Transcript> custom({
    Expression<String>? id,
    Expression<String>? recordingId,
    Expression<String>? fullText,
    Expression<String>? summary,
    Expression<String>? summaryModel,
    Expression<DateTime>? createdAt,
    Expression<String>? summaryJson,
    Expression<DateTime>? summaryAt,
    Expression<String>? summaryPreset,
    Expression<String>? summaryPrompt,
    Expression<String>? summaryStatus,
    Expression<String>? summaryError,
    Expression<DateTime>? summaryErrorAt,
    Expression<String>? summaryErrorModel,
    Expression<String>? speakerLinks,
    Expression<String>? gist,
    Expression<String>? voiceMatches,
    Expression<String>? summaryTranscriptId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (recordingId != null) 'recording_id': recordingId,
      if (fullText != null) 'full_text': fullText,
      if (summary != null) 'summary': summary,
      if (summaryModel != null) 'summary_model': summaryModel,
      if (createdAt != null) 'created_at': createdAt,
      if (summaryJson != null) 'summary_json': summaryJson,
      if (summaryAt != null) 'summary_at': summaryAt,
      if (summaryPreset != null) 'summary_preset': summaryPreset,
      if (summaryPrompt != null) 'summary_prompt': summaryPrompt,
      if (summaryStatus != null) 'summary_status': summaryStatus,
      if (summaryError != null) 'summary_error': summaryError,
      if (summaryErrorAt != null) 'summary_error_at': summaryErrorAt,
      if (summaryErrorModel != null) 'summary_error_model': summaryErrorModel,
      if (speakerLinks != null) 'speaker_links': speakerLinks,
      if (gist != null) 'gist': gist,
      if (voiceMatches != null) 'voice_matches': voiceMatches,
      if (summaryTranscriptId != null)
        'summary_transcript_id': summaryTranscriptId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  TranscriptsCompanion copyWith({
    Value<String>? id,
    Value<String>? recordingId,
    Value<String>? fullText,
    Value<String?>? summary,
    Value<String?>? summaryModel,
    Value<DateTime>? createdAt,
    Value<String?>? summaryJson,
    Value<DateTime?>? summaryAt,
    Value<String?>? summaryPreset,
    Value<String?>? summaryPrompt,
    Value<SummaryStatus>? summaryStatus,
    Value<String?>? summaryError,
    Value<DateTime?>? summaryErrorAt,
    Value<String?>? summaryErrorModel,
    Value<String?>? speakerLinks,
    Value<String?>? gist,
    Value<String?>? voiceMatches,
    Value<String?>? summaryTranscriptId,
    Value<int>? rowid,
  }) {
    return TranscriptsCompanion(
      id: id ?? this.id,
      recordingId: recordingId ?? this.recordingId,
      fullText: fullText ?? this.fullText,
      summary: summary ?? this.summary,
      summaryModel: summaryModel ?? this.summaryModel,
      createdAt: createdAt ?? this.createdAt,
      summaryJson: summaryJson ?? this.summaryJson,
      summaryAt: summaryAt ?? this.summaryAt,
      summaryPreset: summaryPreset ?? this.summaryPreset,
      summaryPrompt: summaryPrompt ?? this.summaryPrompt,
      summaryStatus: summaryStatus ?? this.summaryStatus,
      summaryError: summaryError ?? this.summaryError,
      summaryErrorAt: summaryErrorAt ?? this.summaryErrorAt,
      summaryErrorModel: summaryErrorModel ?? this.summaryErrorModel,
      speakerLinks: speakerLinks ?? this.speakerLinks,
      gist: gist ?? this.gist,
      voiceMatches: voiceMatches ?? this.voiceMatches,
      summaryTranscriptId: summaryTranscriptId ?? this.summaryTranscriptId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (recordingId.present) {
      map['recording_id'] = Variable<String>(recordingId.value);
    }
    if (fullText.present) {
      map['full_text'] = Variable<String>(fullText.value);
    }
    if (summary.present) {
      map['summary'] = Variable<String>(summary.value);
    }
    if (summaryModel.present) {
      map['summary_model'] = Variable<String>(summaryModel.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (summaryJson.present) {
      map['summary_json'] = Variable<String>(summaryJson.value);
    }
    if (summaryAt.present) {
      map['summary_at'] = Variable<DateTime>(summaryAt.value);
    }
    if (summaryPreset.present) {
      map['summary_preset'] = Variable<String>(summaryPreset.value);
    }
    if (summaryPrompt.present) {
      map['summary_prompt'] = Variable<String>(summaryPrompt.value);
    }
    if (summaryStatus.present) {
      map['summary_status'] = Variable<String>(
        $TranscriptsTable.$convertersummaryStatus.toSql(summaryStatus.value),
      );
    }
    if (summaryError.present) {
      map['summary_error'] = Variable<String>(summaryError.value);
    }
    if (summaryErrorAt.present) {
      map['summary_error_at'] = Variable<DateTime>(summaryErrorAt.value);
    }
    if (summaryErrorModel.present) {
      map['summary_error_model'] = Variable<String>(summaryErrorModel.value);
    }
    if (speakerLinks.present) {
      map['speaker_links'] = Variable<String>(speakerLinks.value);
    }
    if (gist.present) {
      map['gist'] = Variable<String>(gist.value);
    }
    if (voiceMatches.present) {
      map['voice_matches'] = Variable<String>(voiceMatches.value);
    }
    if (summaryTranscriptId.present) {
      map['summary_transcript_id'] = Variable<String>(
        summaryTranscriptId.value,
      );
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TranscriptsCompanion(')
          ..write('id: $id, ')
          ..write('recordingId: $recordingId, ')
          ..write('fullText: $fullText, ')
          ..write('summary: $summary, ')
          ..write('summaryModel: $summaryModel, ')
          ..write('createdAt: $createdAt, ')
          ..write('summaryJson: $summaryJson, ')
          ..write('summaryAt: $summaryAt, ')
          ..write('summaryPreset: $summaryPreset, ')
          ..write('summaryPrompt: $summaryPrompt, ')
          ..write('summaryStatus: $summaryStatus, ')
          ..write('summaryError: $summaryError, ')
          ..write('summaryErrorAt: $summaryErrorAt, ')
          ..write('summaryErrorModel: $summaryErrorModel, ')
          ..write('speakerLinks: $speakerLinks, ')
          ..write('gist: $gist, ')
          ..write('voiceMatches: $voiceMatches, ')
          ..write('summaryTranscriptId: $summaryTranscriptId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $TranscriptSegmentsTable extends TranscriptSegments
    with TableInfo<$TranscriptSegmentsTable, TranscriptSegment> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TranscriptSegmentsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _transcriptIdMeta = const VerificationMeta(
    'transcriptId',
  );
  @override
  late final GeneratedColumn<String> transcriptId = GeneratedColumn<String>(
    'transcript_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _speakerIdMeta = const VerificationMeta(
    'speakerId',
  );
  @override
  late final GeneratedColumn<String> speakerId = GeneratedColumn<String>(
    'speaker_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _speakerLabelMeta = const VerificationMeta(
    'speakerLabel',
  );
  @override
  late final GeneratedColumn<String> speakerLabel = GeneratedColumn<String>(
    'speaker_label',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _startMsMeta = const VerificationMeta(
    'startMs',
  );
  @override
  late final GeneratedColumn<int> startMs = GeneratedColumn<int>(
    'start_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _endMsMeta = const VerificationMeta('endMs');
  @override
  late final GeneratedColumn<int> endMs = GeneratedColumn<int>(
    'end_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _segmentTextMeta = const VerificationMeta(
    'segmentText',
  );
  @override
  late final GeneratedColumn<String> segmentText = GeneratedColumn<String>(
    'segment_text',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _orderIndexMeta = const VerificationMeta(
    'orderIndex',
  );
  @override
  late final GeneratedColumn<int> orderIndex = GeneratedColumn<int>(
    'order_index',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    transcriptId,
    speakerId,
    speakerLabel,
    startMs,
    endMs,
    segmentText,
    orderIndex,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'transcript_segments';
  @override
  VerificationContext validateIntegrity(
    Insertable<TranscriptSegment> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('transcript_id')) {
      context.handle(
        _transcriptIdMeta,
        transcriptId.isAcceptableOrUnknown(
          data['transcript_id']!,
          _transcriptIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_transcriptIdMeta);
    }
    if (data.containsKey('speaker_id')) {
      context.handle(
        _speakerIdMeta,
        speakerId.isAcceptableOrUnknown(data['speaker_id']!, _speakerIdMeta),
      );
    } else if (isInserting) {
      context.missing(_speakerIdMeta);
    }
    if (data.containsKey('speaker_label')) {
      context.handle(
        _speakerLabelMeta,
        speakerLabel.isAcceptableOrUnknown(
          data['speaker_label']!,
          _speakerLabelMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_speakerLabelMeta);
    }
    if (data.containsKey('start_ms')) {
      context.handle(
        _startMsMeta,
        startMs.isAcceptableOrUnknown(data['start_ms']!, _startMsMeta),
      );
    } else if (isInserting) {
      context.missing(_startMsMeta);
    }
    if (data.containsKey('end_ms')) {
      context.handle(
        _endMsMeta,
        endMs.isAcceptableOrUnknown(data['end_ms']!, _endMsMeta),
      );
    } else if (isInserting) {
      context.missing(_endMsMeta);
    }
    if (data.containsKey('segment_text')) {
      context.handle(
        _segmentTextMeta,
        segmentText.isAcceptableOrUnknown(
          data['segment_text']!,
          _segmentTextMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_segmentTextMeta);
    }
    if (data.containsKey('order_index')) {
      context.handle(
        _orderIndexMeta,
        orderIndex.isAcceptableOrUnknown(data['order_index']!, _orderIndexMeta),
      );
    } else if (isInserting) {
      context.missing(_orderIndexMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  TranscriptSegment map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TranscriptSegment(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      transcriptId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}transcript_id'],
      )!,
      speakerId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}speaker_id'],
      )!,
      speakerLabel: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}speaker_label'],
      )!,
      startMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}start_ms'],
      )!,
      endMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}end_ms'],
      )!,
      segmentText: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}segment_text'],
      )!,
      orderIndex: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}order_index'],
      )!,
    );
  }

  @override
  $TranscriptSegmentsTable createAlias(String alias) {
    return $TranscriptSegmentsTable(attachedDatabase, alias);
  }
}

class TranscriptSegment extends DataClass
    implements Insertable<TranscriptSegment> {
  final int id;
  final String transcriptId;
  final String speakerId;
  final String speakerLabel;
  final int startMs;
  final int endMs;
  final String segmentText;
  final int orderIndex;
  const TranscriptSegment({
    required this.id,
    required this.transcriptId,
    required this.speakerId,
    required this.speakerLabel,
    required this.startMs,
    required this.endMs,
    required this.segmentText,
    required this.orderIndex,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['transcript_id'] = Variable<String>(transcriptId);
    map['speaker_id'] = Variable<String>(speakerId);
    map['speaker_label'] = Variable<String>(speakerLabel);
    map['start_ms'] = Variable<int>(startMs);
    map['end_ms'] = Variable<int>(endMs);
    map['segment_text'] = Variable<String>(segmentText);
    map['order_index'] = Variable<int>(orderIndex);
    return map;
  }

  TranscriptSegmentsCompanion toCompanion(bool nullToAbsent) {
    return TranscriptSegmentsCompanion(
      id: Value(id),
      transcriptId: Value(transcriptId),
      speakerId: Value(speakerId),
      speakerLabel: Value(speakerLabel),
      startMs: Value(startMs),
      endMs: Value(endMs),
      segmentText: Value(segmentText),
      orderIndex: Value(orderIndex),
    );
  }

  factory TranscriptSegment.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TranscriptSegment(
      id: serializer.fromJson<int>(json['id']),
      transcriptId: serializer.fromJson<String>(json['transcriptId']),
      speakerId: serializer.fromJson<String>(json['speakerId']),
      speakerLabel: serializer.fromJson<String>(json['speakerLabel']),
      startMs: serializer.fromJson<int>(json['startMs']),
      endMs: serializer.fromJson<int>(json['endMs']),
      segmentText: serializer.fromJson<String>(json['segmentText']),
      orderIndex: serializer.fromJson<int>(json['orderIndex']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'transcriptId': serializer.toJson<String>(transcriptId),
      'speakerId': serializer.toJson<String>(speakerId),
      'speakerLabel': serializer.toJson<String>(speakerLabel),
      'startMs': serializer.toJson<int>(startMs),
      'endMs': serializer.toJson<int>(endMs),
      'segmentText': serializer.toJson<String>(segmentText),
      'orderIndex': serializer.toJson<int>(orderIndex),
    };
  }

  TranscriptSegment copyWith({
    int? id,
    String? transcriptId,
    String? speakerId,
    String? speakerLabel,
    int? startMs,
    int? endMs,
    String? segmentText,
    int? orderIndex,
  }) => TranscriptSegment(
    id: id ?? this.id,
    transcriptId: transcriptId ?? this.transcriptId,
    speakerId: speakerId ?? this.speakerId,
    speakerLabel: speakerLabel ?? this.speakerLabel,
    startMs: startMs ?? this.startMs,
    endMs: endMs ?? this.endMs,
    segmentText: segmentText ?? this.segmentText,
    orderIndex: orderIndex ?? this.orderIndex,
  );
  TranscriptSegment copyWithCompanion(TranscriptSegmentsCompanion data) {
    return TranscriptSegment(
      id: data.id.present ? data.id.value : this.id,
      transcriptId: data.transcriptId.present
          ? data.transcriptId.value
          : this.transcriptId,
      speakerId: data.speakerId.present ? data.speakerId.value : this.speakerId,
      speakerLabel: data.speakerLabel.present
          ? data.speakerLabel.value
          : this.speakerLabel,
      startMs: data.startMs.present ? data.startMs.value : this.startMs,
      endMs: data.endMs.present ? data.endMs.value : this.endMs,
      segmentText: data.segmentText.present
          ? data.segmentText.value
          : this.segmentText,
      orderIndex: data.orderIndex.present
          ? data.orderIndex.value
          : this.orderIndex,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TranscriptSegment(')
          ..write('id: $id, ')
          ..write('transcriptId: $transcriptId, ')
          ..write('speakerId: $speakerId, ')
          ..write('speakerLabel: $speakerLabel, ')
          ..write('startMs: $startMs, ')
          ..write('endMs: $endMs, ')
          ..write('segmentText: $segmentText, ')
          ..write('orderIndex: $orderIndex')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    transcriptId,
    speakerId,
    speakerLabel,
    startMs,
    endMs,
    segmentText,
    orderIndex,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TranscriptSegment &&
          other.id == this.id &&
          other.transcriptId == this.transcriptId &&
          other.speakerId == this.speakerId &&
          other.speakerLabel == this.speakerLabel &&
          other.startMs == this.startMs &&
          other.endMs == this.endMs &&
          other.segmentText == this.segmentText &&
          other.orderIndex == this.orderIndex);
}

class TranscriptSegmentsCompanion extends UpdateCompanion<TranscriptSegment> {
  final Value<int> id;
  final Value<String> transcriptId;
  final Value<String> speakerId;
  final Value<String> speakerLabel;
  final Value<int> startMs;
  final Value<int> endMs;
  final Value<String> segmentText;
  final Value<int> orderIndex;
  const TranscriptSegmentsCompanion({
    this.id = const Value.absent(),
    this.transcriptId = const Value.absent(),
    this.speakerId = const Value.absent(),
    this.speakerLabel = const Value.absent(),
    this.startMs = const Value.absent(),
    this.endMs = const Value.absent(),
    this.segmentText = const Value.absent(),
    this.orderIndex = const Value.absent(),
  });
  TranscriptSegmentsCompanion.insert({
    this.id = const Value.absent(),
    required String transcriptId,
    required String speakerId,
    required String speakerLabel,
    required int startMs,
    required int endMs,
    required String segmentText,
    required int orderIndex,
  }) : transcriptId = Value(transcriptId),
       speakerId = Value(speakerId),
       speakerLabel = Value(speakerLabel),
       startMs = Value(startMs),
       endMs = Value(endMs),
       segmentText = Value(segmentText),
       orderIndex = Value(orderIndex);
  static Insertable<TranscriptSegment> custom({
    Expression<int>? id,
    Expression<String>? transcriptId,
    Expression<String>? speakerId,
    Expression<String>? speakerLabel,
    Expression<int>? startMs,
    Expression<int>? endMs,
    Expression<String>? segmentText,
    Expression<int>? orderIndex,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (transcriptId != null) 'transcript_id': transcriptId,
      if (speakerId != null) 'speaker_id': speakerId,
      if (speakerLabel != null) 'speaker_label': speakerLabel,
      if (startMs != null) 'start_ms': startMs,
      if (endMs != null) 'end_ms': endMs,
      if (segmentText != null) 'segment_text': segmentText,
      if (orderIndex != null) 'order_index': orderIndex,
    });
  }

  TranscriptSegmentsCompanion copyWith({
    Value<int>? id,
    Value<String>? transcriptId,
    Value<String>? speakerId,
    Value<String>? speakerLabel,
    Value<int>? startMs,
    Value<int>? endMs,
    Value<String>? segmentText,
    Value<int>? orderIndex,
  }) {
    return TranscriptSegmentsCompanion(
      id: id ?? this.id,
      transcriptId: transcriptId ?? this.transcriptId,
      speakerId: speakerId ?? this.speakerId,
      speakerLabel: speakerLabel ?? this.speakerLabel,
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      segmentText: segmentText ?? this.segmentText,
      orderIndex: orderIndex ?? this.orderIndex,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (transcriptId.present) {
      map['transcript_id'] = Variable<String>(transcriptId.value);
    }
    if (speakerId.present) {
      map['speaker_id'] = Variable<String>(speakerId.value);
    }
    if (speakerLabel.present) {
      map['speaker_label'] = Variable<String>(speakerLabel.value);
    }
    if (startMs.present) {
      map['start_ms'] = Variable<int>(startMs.value);
    }
    if (endMs.present) {
      map['end_ms'] = Variable<int>(endMs.value);
    }
    if (segmentText.present) {
      map['segment_text'] = Variable<String>(segmentText.value);
    }
    if (orderIndex.present) {
      map['order_index'] = Variable<int>(orderIndex.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TranscriptSegmentsCompanion(')
          ..write('id: $id, ')
          ..write('transcriptId: $transcriptId, ')
          ..write('speakerId: $speakerId, ')
          ..write('speakerLabel: $speakerLabel, ')
          ..write('startMs: $startMs, ')
          ..write('endMs: $endMs, ')
          ..write('segmentText: $segmentText, ')
          ..write('orderIndex: $orderIndex')
          ..write(')'))
        .toString();
  }
}

class $ChatMessagesTable extends ChatMessages
    with TableInfo<$ChatMessagesTable, ChatMessage> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ChatMessagesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _recordingIdMeta = const VerificationMeta(
    'recordingId',
  );
  @override
  late final GeneratedColumn<String> recordingId = GeneratedColumn<String>(
    'recording_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _roleMeta = const VerificationMeta('role');
  @override
  late final GeneratedColumn<String> role = GeneratedColumn<String>(
    'role',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _contentMeta = const VerificationMeta(
    'content',
  );
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
    'content',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _modelMeta = const VerificationMeta('model');
  @override
  late final GeneratedColumn<String> model = GeneratedColumn<String>(
    'model',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  static const VerificationMeta _costUsdMeta = const VerificationMeta(
    'costUsd',
  );
  @override
  late final GeneratedColumn<double> costUsd = GeneratedColumn<double>(
    'cost_usd',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sourcesMeta = const VerificationMeta(
    'sources',
  );
  @override
  late final GeneratedColumn<String> sources = GeneratedColumn<String>(
    'sources',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _stoppedMeta = const VerificationMeta(
    'stopped',
  );
  @override
  late final GeneratedColumn<bool> stopped = GeneratedColumn<bool>(
    'stopped',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("stopped" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _transcriptIdMeta = const VerificationMeta(
    'transcriptId',
  );
  @override
  late final GeneratedColumn<String> transcriptId = GeneratedColumn<String>(
    'transcript_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    recordingId,
    role,
    content,
    model,
    createdAt,
    costUsd,
    sources,
    stopped,
    transcriptId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'chat_messages';
  @override
  VerificationContext validateIntegrity(
    Insertable<ChatMessage> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('recording_id')) {
      context.handle(
        _recordingIdMeta,
        recordingId.isAcceptableOrUnknown(
          data['recording_id']!,
          _recordingIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_recordingIdMeta);
    }
    if (data.containsKey('role')) {
      context.handle(
        _roleMeta,
        role.isAcceptableOrUnknown(data['role']!, _roleMeta),
      );
    } else if (isInserting) {
      context.missing(_roleMeta);
    }
    if (data.containsKey('content')) {
      context.handle(
        _contentMeta,
        content.isAcceptableOrUnknown(data['content']!, _contentMeta),
      );
    } else if (isInserting) {
      context.missing(_contentMeta);
    }
    if (data.containsKey('model')) {
      context.handle(
        _modelMeta,
        model.isAcceptableOrUnknown(data['model']!, _modelMeta),
      );
    } else if (isInserting) {
      context.missing(_modelMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    if (data.containsKey('cost_usd')) {
      context.handle(
        _costUsdMeta,
        costUsd.isAcceptableOrUnknown(data['cost_usd']!, _costUsdMeta),
      );
    }
    if (data.containsKey('sources')) {
      context.handle(
        _sourcesMeta,
        sources.isAcceptableOrUnknown(data['sources']!, _sourcesMeta),
      );
    }
    if (data.containsKey('stopped')) {
      context.handle(
        _stoppedMeta,
        stopped.isAcceptableOrUnknown(data['stopped']!, _stoppedMeta),
      );
    }
    if (data.containsKey('transcript_id')) {
      context.handle(
        _transcriptIdMeta,
        transcriptId.isAcceptableOrUnknown(
          data['transcript_id']!,
          _transcriptIdMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ChatMessage map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ChatMessage(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      recordingId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}recording_id'],
      )!,
      role: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}role'],
      )!,
      content: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}content'],
      )!,
      model: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}model'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      costUsd: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}cost_usd'],
      ),
      sources: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sources'],
      ),
      stopped: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}stopped'],
      )!,
      transcriptId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}transcript_id'],
      ),
    );
  }

  @override
  $ChatMessagesTable createAlias(String alias) {
    return $ChatMessagesTable(attachedDatabase, alias);
  }
}

class ChatMessage extends DataClass implements Insertable<ChatMessage> {
  final String id;
  final String recordingId;
  final String role;
  final String content;
  final String model;
  final DateTime createdAt;
  final double? costUsd;

  /// JSON array of `transcript_segments.id` the answer cites, e.g. `[12, 40]`.
  final String? sources;
  final bool stopped;

  /// The transcript this question or answer used. Transcribe again keeps the
  /// chat, so a row whose id isn't the recording's current transcript is
  /// from an older one. Null counts as the current transcript.
  final String? transcriptId;
  const ChatMessage({
    required this.id,
    required this.recordingId,
    required this.role,
    required this.content,
    required this.model,
    required this.createdAt,
    this.costUsd,
    this.sources,
    required this.stopped,
    this.transcriptId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['recording_id'] = Variable<String>(recordingId);
    map['role'] = Variable<String>(role);
    map['content'] = Variable<String>(content);
    map['model'] = Variable<String>(model);
    map['created_at'] = Variable<DateTime>(createdAt);
    if (!nullToAbsent || costUsd != null) {
      map['cost_usd'] = Variable<double>(costUsd);
    }
    if (!nullToAbsent || sources != null) {
      map['sources'] = Variable<String>(sources);
    }
    map['stopped'] = Variable<bool>(stopped);
    if (!nullToAbsent || transcriptId != null) {
      map['transcript_id'] = Variable<String>(transcriptId);
    }
    return map;
  }

  ChatMessagesCompanion toCompanion(bool nullToAbsent) {
    return ChatMessagesCompanion(
      id: Value(id),
      recordingId: Value(recordingId),
      role: Value(role),
      content: Value(content),
      model: Value(model),
      createdAt: Value(createdAt),
      costUsd: costUsd == null && nullToAbsent
          ? const Value.absent()
          : Value(costUsd),
      sources: sources == null && nullToAbsent
          ? const Value.absent()
          : Value(sources),
      stopped: Value(stopped),
      transcriptId: transcriptId == null && nullToAbsent
          ? const Value.absent()
          : Value(transcriptId),
    );
  }

  factory ChatMessage.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ChatMessage(
      id: serializer.fromJson<String>(json['id']),
      recordingId: serializer.fromJson<String>(json['recordingId']),
      role: serializer.fromJson<String>(json['role']),
      content: serializer.fromJson<String>(json['content']),
      model: serializer.fromJson<String>(json['model']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      costUsd: serializer.fromJson<double?>(json['costUsd']),
      sources: serializer.fromJson<String?>(json['sources']),
      stopped: serializer.fromJson<bool>(json['stopped']),
      transcriptId: serializer.fromJson<String?>(json['transcriptId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'recordingId': serializer.toJson<String>(recordingId),
      'role': serializer.toJson<String>(role),
      'content': serializer.toJson<String>(content),
      'model': serializer.toJson<String>(model),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'costUsd': serializer.toJson<double?>(costUsd),
      'sources': serializer.toJson<String?>(sources),
      'stopped': serializer.toJson<bool>(stopped),
      'transcriptId': serializer.toJson<String?>(transcriptId),
    };
  }

  ChatMessage copyWith({
    String? id,
    String? recordingId,
    String? role,
    String? content,
    String? model,
    DateTime? createdAt,
    Value<double?> costUsd = const Value.absent(),
    Value<String?> sources = const Value.absent(),
    bool? stopped,
    Value<String?> transcriptId = const Value.absent(),
  }) => ChatMessage(
    id: id ?? this.id,
    recordingId: recordingId ?? this.recordingId,
    role: role ?? this.role,
    content: content ?? this.content,
    model: model ?? this.model,
    createdAt: createdAt ?? this.createdAt,
    costUsd: costUsd.present ? costUsd.value : this.costUsd,
    sources: sources.present ? sources.value : this.sources,
    stopped: stopped ?? this.stopped,
    transcriptId: transcriptId.present ? transcriptId.value : this.transcriptId,
  );
  ChatMessage copyWithCompanion(ChatMessagesCompanion data) {
    return ChatMessage(
      id: data.id.present ? data.id.value : this.id,
      recordingId: data.recordingId.present
          ? data.recordingId.value
          : this.recordingId,
      role: data.role.present ? data.role.value : this.role,
      content: data.content.present ? data.content.value : this.content,
      model: data.model.present ? data.model.value : this.model,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      costUsd: data.costUsd.present ? data.costUsd.value : this.costUsd,
      sources: data.sources.present ? data.sources.value : this.sources,
      stopped: data.stopped.present ? data.stopped.value : this.stopped,
      transcriptId: data.transcriptId.present
          ? data.transcriptId.value
          : this.transcriptId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ChatMessage(')
          ..write('id: $id, ')
          ..write('recordingId: $recordingId, ')
          ..write('role: $role, ')
          ..write('content: $content, ')
          ..write('model: $model, ')
          ..write('createdAt: $createdAt, ')
          ..write('costUsd: $costUsd, ')
          ..write('sources: $sources, ')
          ..write('stopped: $stopped, ')
          ..write('transcriptId: $transcriptId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    recordingId,
    role,
    content,
    model,
    createdAt,
    costUsd,
    sources,
    stopped,
    transcriptId,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ChatMessage &&
          other.id == this.id &&
          other.recordingId == this.recordingId &&
          other.role == this.role &&
          other.content == this.content &&
          other.model == this.model &&
          other.createdAt == this.createdAt &&
          other.costUsd == this.costUsd &&
          other.sources == this.sources &&
          other.stopped == this.stopped &&
          other.transcriptId == this.transcriptId);
}

class ChatMessagesCompanion extends UpdateCompanion<ChatMessage> {
  final Value<String> id;
  final Value<String> recordingId;
  final Value<String> role;
  final Value<String> content;
  final Value<String> model;
  final Value<DateTime> createdAt;
  final Value<double?> costUsd;
  final Value<String?> sources;
  final Value<bool> stopped;
  final Value<String?> transcriptId;
  final Value<int> rowid;
  const ChatMessagesCompanion({
    this.id = const Value.absent(),
    this.recordingId = const Value.absent(),
    this.role = const Value.absent(),
    this.content = const Value.absent(),
    this.model = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.costUsd = const Value.absent(),
    this.sources = const Value.absent(),
    this.stopped = const Value.absent(),
    this.transcriptId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ChatMessagesCompanion.insert({
    required String id,
    required String recordingId,
    required String role,
    required String content,
    required String model,
    this.createdAt = const Value.absent(),
    this.costUsd = const Value.absent(),
    this.sources = const Value.absent(),
    this.stopped = const Value.absent(),
    this.transcriptId = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       recordingId = Value(recordingId),
       role = Value(role),
       content = Value(content),
       model = Value(model);
  static Insertable<ChatMessage> custom({
    Expression<String>? id,
    Expression<String>? recordingId,
    Expression<String>? role,
    Expression<String>? content,
    Expression<String>? model,
    Expression<DateTime>? createdAt,
    Expression<double>? costUsd,
    Expression<String>? sources,
    Expression<bool>? stopped,
    Expression<String>? transcriptId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (recordingId != null) 'recording_id': recordingId,
      if (role != null) 'role': role,
      if (content != null) 'content': content,
      if (model != null) 'model': model,
      if (createdAt != null) 'created_at': createdAt,
      if (costUsd != null) 'cost_usd': costUsd,
      if (sources != null) 'sources': sources,
      if (stopped != null) 'stopped': stopped,
      if (transcriptId != null) 'transcript_id': transcriptId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ChatMessagesCompanion copyWith({
    Value<String>? id,
    Value<String>? recordingId,
    Value<String>? role,
    Value<String>? content,
    Value<String>? model,
    Value<DateTime>? createdAt,
    Value<double?>? costUsd,
    Value<String?>? sources,
    Value<bool>? stopped,
    Value<String?>? transcriptId,
    Value<int>? rowid,
  }) {
    return ChatMessagesCompanion(
      id: id ?? this.id,
      recordingId: recordingId ?? this.recordingId,
      role: role ?? this.role,
      content: content ?? this.content,
      model: model ?? this.model,
      createdAt: createdAt ?? this.createdAt,
      costUsd: costUsd ?? this.costUsd,
      sources: sources ?? this.sources,
      stopped: stopped ?? this.stopped,
      transcriptId: transcriptId ?? this.transcriptId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (recordingId.present) {
      map['recording_id'] = Variable<String>(recordingId.value);
    }
    if (role.present) {
      map['role'] = Variable<String>(role.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (model.present) {
      map['model'] = Variable<String>(model.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (costUsd.present) {
      map['cost_usd'] = Variable<double>(costUsd.value);
    }
    if (sources.present) {
      map['sources'] = Variable<String>(sources.value);
    }
    if (stopped.present) {
      map['stopped'] = Variable<bool>(stopped.value);
    }
    if (transcriptId.present) {
      map['transcript_id'] = Variable<String>(transcriptId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ChatMessagesCompanion(')
          ..write('id: $id, ')
          ..write('recordingId: $recordingId, ')
          ..write('role: $role, ')
          ..write('content: $content, ')
          ..write('model: $model, ')
          ..write('createdAt: $createdAt, ')
          ..write('costUsd: $costUsd, ')
          ..write('sources: $sources, ')
          ..write('stopped: $stopped, ')
          ..write('transcriptId: $transcriptId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $UsageLogsTable extends UsageLogs
    with TableInfo<$UsageLogsTable, UsageLog> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $UsageLogsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _operationTypeMeta = const VerificationMeta(
    'operationType',
  );
  @override
  late final GeneratedColumn<String> operationType = GeneratedColumn<String>(
    'operation_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _modelMeta = const VerificationMeta('model');
  @override
  late final GeneratedColumn<String> model = GeneratedColumn<String>(
    'model',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _providerMeta = const VerificationMeta(
    'provider',
  );
  @override
  late final GeneratedColumn<String> provider = GeneratedColumn<String>(
    'provider',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _inputTokensMeta = const VerificationMeta(
    'inputTokens',
  );
  @override
  late final GeneratedColumn<int> inputTokens = GeneratedColumn<int>(
    'input_tokens',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _outputTokensMeta = const VerificationMeta(
    'outputTokens',
  );
  @override
  late final GeneratedColumn<int> outputTokens = GeneratedColumn<int>(
    'output_tokens',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _audioDurationSecondsMeta =
      const VerificationMeta('audioDurationSeconds');
  @override
  late final GeneratedColumn<int> audioDurationSeconds = GeneratedColumn<int>(
    'audio_duration_seconds',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _costUsdMeta = const VerificationMeta(
    'costUsd',
  );
  @override
  late final GeneratedColumn<double> costUsd = GeneratedColumn<double>(
    'cost_usd',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _recordingIdMeta = const VerificationMeta(
    'recordingId',
  );
  @override
  late final GeneratedColumn<String> recordingId = GeneratedColumn<String>(
    'recording_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    operationType,
    model,
    provider,
    inputTokens,
    outputTokens,
    audioDurationSeconds,
    costUsd,
    recordingId,
    createdAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'usage_logs';
  @override
  VerificationContext validateIntegrity(
    Insertable<UsageLog> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('operation_type')) {
      context.handle(
        _operationTypeMeta,
        operationType.isAcceptableOrUnknown(
          data['operation_type']!,
          _operationTypeMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_operationTypeMeta);
    }
    if (data.containsKey('model')) {
      context.handle(
        _modelMeta,
        model.isAcceptableOrUnknown(data['model']!, _modelMeta),
      );
    } else if (isInserting) {
      context.missing(_modelMeta);
    }
    if (data.containsKey('provider')) {
      context.handle(
        _providerMeta,
        provider.isAcceptableOrUnknown(data['provider']!, _providerMeta),
      );
    } else if (isInserting) {
      context.missing(_providerMeta);
    }
    if (data.containsKey('input_tokens')) {
      context.handle(
        _inputTokensMeta,
        inputTokens.isAcceptableOrUnknown(
          data['input_tokens']!,
          _inputTokensMeta,
        ),
      );
    }
    if (data.containsKey('output_tokens')) {
      context.handle(
        _outputTokensMeta,
        outputTokens.isAcceptableOrUnknown(
          data['output_tokens']!,
          _outputTokensMeta,
        ),
      );
    }
    if (data.containsKey('audio_duration_seconds')) {
      context.handle(
        _audioDurationSecondsMeta,
        audioDurationSeconds.isAcceptableOrUnknown(
          data['audio_duration_seconds']!,
          _audioDurationSecondsMeta,
        ),
      );
    }
    if (data.containsKey('cost_usd')) {
      context.handle(
        _costUsdMeta,
        costUsd.isAcceptableOrUnknown(data['cost_usd']!, _costUsdMeta),
      );
    } else if (isInserting) {
      context.missing(_costUsdMeta);
    }
    if (data.containsKey('recording_id')) {
      context.handle(
        _recordingIdMeta,
        recordingId.isAcceptableOrUnknown(
          data['recording_id']!,
          _recordingIdMeta,
        ),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  UsageLog map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return UsageLog(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      operationType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}operation_type'],
      )!,
      model: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}model'],
      )!,
      provider: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}provider'],
      )!,
      inputTokens: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}input_tokens'],
      )!,
      outputTokens: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}output_tokens'],
      )!,
      audioDurationSeconds: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}audio_duration_seconds'],
      )!,
      costUsd: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}cost_usd'],
      )!,
      recordingId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}recording_id'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $UsageLogsTable createAlias(String alias) {
    return $UsageLogsTable(attachedDatabase, alias);
  }
}

class UsageLog extends DataClass implements Insertable<UsageLog> {
  final int id;
  final String operationType;
  final String model;
  final String provider;
  final int inputTokens;
  final int outputTokens;
  final int audioDurationSeconds;
  final double costUsd;
  final String? recordingId;
  final DateTime createdAt;
  const UsageLog({
    required this.id,
    required this.operationType,
    required this.model,
    required this.provider,
    required this.inputTokens,
    required this.outputTokens,
    required this.audioDurationSeconds,
    required this.costUsd,
    this.recordingId,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['operation_type'] = Variable<String>(operationType);
    map['model'] = Variable<String>(model);
    map['provider'] = Variable<String>(provider);
    map['input_tokens'] = Variable<int>(inputTokens);
    map['output_tokens'] = Variable<int>(outputTokens);
    map['audio_duration_seconds'] = Variable<int>(audioDurationSeconds);
    map['cost_usd'] = Variable<double>(costUsd);
    if (!nullToAbsent || recordingId != null) {
      map['recording_id'] = Variable<String>(recordingId);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  UsageLogsCompanion toCompanion(bool nullToAbsent) {
    return UsageLogsCompanion(
      id: Value(id),
      operationType: Value(operationType),
      model: Value(model),
      provider: Value(provider),
      inputTokens: Value(inputTokens),
      outputTokens: Value(outputTokens),
      audioDurationSeconds: Value(audioDurationSeconds),
      costUsd: Value(costUsd),
      recordingId: recordingId == null && nullToAbsent
          ? const Value.absent()
          : Value(recordingId),
      createdAt: Value(createdAt),
    );
  }

  factory UsageLog.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return UsageLog(
      id: serializer.fromJson<int>(json['id']),
      operationType: serializer.fromJson<String>(json['operationType']),
      model: serializer.fromJson<String>(json['model']),
      provider: serializer.fromJson<String>(json['provider']),
      inputTokens: serializer.fromJson<int>(json['inputTokens']),
      outputTokens: serializer.fromJson<int>(json['outputTokens']),
      audioDurationSeconds: serializer.fromJson<int>(
        json['audioDurationSeconds'],
      ),
      costUsd: serializer.fromJson<double>(json['costUsd']),
      recordingId: serializer.fromJson<String?>(json['recordingId']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'operationType': serializer.toJson<String>(operationType),
      'model': serializer.toJson<String>(model),
      'provider': serializer.toJson<String>(provider),
      'inputTokens': serializer.toJson<int>(inputTokens),
      'outputTokens': serializer.toJson<int>(outputTokens),
      'audioDurationSeconds': serializer.toJson<int>(audioDurationSeconds),
      'costUsd': serializer.toJson<double>(costUsd),
      'recordingId': serializer.toJson<String?>(recordingId),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  UsageLog copyWith({
    int? id,
    String? operationType,
    String? model,
    String? provider,
    int? inputTokens,
    int? outputTokens,
    int? audioDurationSeconds,
    double? costUsd,
    Value<String?> recordingId = const Value.absent(),
    DateTime? createdAt,
  }) => UsageLog(
    id: id ?? this.id,
    operationType: operationType ?? this.operationType,
    model: model ?? this.model,
    provider: provider ?? this.provider,
    inputTokens: inputTokens ?? this.inputTokens,
    outputTokens: outputTokens ?? this.outputTokens,
    audioDurationSeconds: audioDurationSeconds ?? this.audioDurationSeconds,
    costUsd: costUsd ?? this.costUsd,
    recordingId: recordingId.present ? recordingId.value : this.recordingId,
    createdAt: createdAt ?? this.createdAt,
  );
  UsageLog copyWithCompanion(UsageLogsCompanion data) {
    return UsageLog(
      id: data.id.present ? data.id.value : this.id,
      operationType: data.operationType.present
          ? data.operationType.value
          : this.operationType,
      model: data.model.present ? data.model.value : this.model,
      provider: data.provider.present ? data.provider.value : this.provider,
      inputTokens: data.inputTokens.present
          ? data.inputTokens.value
          : this.inputTokens,
      outputTokens: data.outputTokens.present
          ? data.outputTokens.value
          : this.outputTokens,
      audioDurationSeconds: data.audioDurationSeconds.present
          ? data.audioDurationSeconds.value
          : this.audioDurationSeconds,
      costUsd: data.costUsd.present ? data.costUsd.value : this.costUsd,
      recordingId: data.recordingId.present
          ? data.recordingId.value
          : this.recordingId,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('UsageLog(')
          ..write('id: $id, ')
          ..write('operationType: $operationType, ')
          ..write('model: $model, ')
          ..write('provider: $provider, ')
          ..write('inputTokens: $inputTokens, ')
          ..write('outputTokens: $outputTokens, ')
          ..write('audioDurationSeconds: $audioDurationSeconds, ')
          ..write('costUsd: $costUsd, ')
          ..write('recordingId: $recordingId, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    operationType,
    model,
    provider,
    inputTokens,
    outputTokens,
    audioDurationSeconds,
    costUsd,
    recordingId,
    createdAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is UsageLog &&
          other.id == this.id &&
          other.operationType == this.operationType &&
          other.model == this.model &&
          other.provider == this.provider &&
          other.inputTokens == this.inputTokens &&
          other.outputTokens == this.outputTokens &&
          other.audioDurationSeconds == this.audioDurationSeconds &&
          other.costUsd == this.costUsd &&
          other.recordingId == this.recordingId &&
          other.createdAt == this.createdAt);
}

class UsageLogsCompanion extends UpdateCompanion<UsageLog> {
  final Value<int> id;
  final Value<String> operationType;
  final Value<String> model;
  final Value<String> provider;
  final Value<int> inputTokens;
  final Value<int> outputTokens;
  final Value<int> audioDurationSeconds;
  final Value<double> costUsd;
  final Value<String?> recordingId;
  final Value<DateTime> createdAt;
  const UsageLogsCompanion({
    this.id = const Value.absent(),
    this.operationType = const Value.absent(),
    this.model = const Value.absent(),
    this.provider = const Value.absent(),
    this.inputTokens = const Value.absent(),
    this.outputTokens = const Value.absent(),
    this.audioDurationSeconds = const Value.absent(),
    this.costUsd = const Value.absent(),
    this.recordingId = const Value.absent(),
    this.createdAt = const Value.absent(),
  });
  UsageLogsCompanion.insert({
    this.id = const Value.absent(),
    required String operationType,
    required String model,
    required String provider,
    this.inputTokens = const Value.absent(),
    this.outputTokens = const Value.absent(),
    this.audioDurationSeconds = const Value.absent(),
    required double costUsd,
    this.recordingId = const Value.absent(),
    this.createdAt = const Value.absent(),
  }) : operationType = Value(operationType),
       model = Value(model),
       provider = Value(provider),
       costUsd = Value(costUsd);
  static Insertable<UsageLog> custom({
    Expression<int>? id,
    Expression<String>? operationType,
    Expression<String>? model,
    Expression<String>? provider,
    Expression<int>? inputTokens,
    Expression<int>? outputTokens,
    Expression<int>? audioDurationSeconds,
    Expression<double>? costUsd,
    Expression<String>? recordingId,
    Expression<DateTime>? createdAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (operationType != null) 'operation_type': operationType,
      if (model != null) 'model': model,
      if (provider != null) 'provider': provider,
      if (inputTokens != null) 'input_tokens': inputTokens,
      if (outputTokens != null) 'output_tokens': outputTokens,
      if (audioDurationSeconds != null)
        'audio_duration_seconds': audioDurationSeconds,
      if (costUsd != null) 'cost_usd': costUsd,
      if (recordingId != null) 'recording_id': recordingId,
      if (createdAt != null) 'created_at': createdAt,
    });
  }

  UsageLogsCompanion copyWith({
    Value<int>? id,
    Value<String>? operationType,
    Value<String>? model,
    Value<String>? provider,
    Value<int>? inputTokens,
    Value<int>? outputTokens,
    Value<int>? audioDurationSeconds,
    Value<double>? costUsd,
    Value<String?>? recordingId,
    Value<DateTime>? createdAt,
  }) {
    return UsageLogsCompanion(
      id: id ?? this.id,
      operationType: operationType ?? this.operationType,
      model: model ?? this.model,
      provider: provider ?? this.provider,
      inputTokens: inputTokens ?? this.inputTokens,
      outputTokens: outputTokens ?? this.outputTokens,
      audioDurationSeconds: audioDurationSeconds ?? this.audioDurationSeconds,
      costUsd: costUsd ?? this.costUsd,
      recordingId: recordingId ?? this.recordingId,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (operationType.present) {
      map['operation_type'] = Variable<String>(operationType.value);
    }
    if (model.present) {
      map['model'] = Variable<String>(model.value);
    }
    if (provider.present) {
      map['provider'] = Variable<String>(provider.value);
    }
    if (inputTokens.present) {
      map['input_tokens'] = Variable<int>(inputTokens.value);
    }
    if (outputTokens.present) {
      map['output_tokens'] = Variable<int>(outputTokens.value);
    }
    if (audioDurationSeconds.present) {
      map['audio_duration_seconds'] = Variable<int>(audioDurationSeconds.value);
    }
    if (costUsd.present) {
      map['cost_usd'] = Variable<double>(costUsd.value);
    }
    if (recordingId.present) {
      map['recording_id'] = Variable<String>(recordingId.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('UsageLogsCompanion(')
          ..write('id: $id, ')
          ..write('operationType: $operationType, ')
          ..write('model: $model, ')
          ..write('provider: $provider, ')
          ..write('inputTokens: $inputTokens, ')
          ..write('outputTokens: $outputTokens, ')
          ..write('audioDurationSeconds: $audioDurationSeconds, ')
          ..write('costUsd: $costUsd, ')
          ..write('recordingId: $recordingId, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }
}

class $RecordingTagsTable extends RecordingTags
    with TableInfo<$RecordingTagsTable, RecordingTag> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RecordingTagsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _recordingIdMeta = const VerificationMeta(
    'recordingId',
  );
  @override
  late final GeneratedColumn<String> recordingId = GeneratedColumn<String>(
    'recording_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _tagMeta = const VerificationMeta('tag');
  @override
  late final GeneratedColumn<String> tag = GeneratedColumn<String>(
    'tag',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _isAutoGeneratedMeta = const VerificationMeta(
    'isAutoGenerated',
  );
  @override
  late final GeneratedColumn<bool> isAutoGenerated = GeneratedColumn<bool>(
    'is_auto_generated',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("is_auto_generated" IN (0, 1))',
    ),
    defaultValue: const Constant(true),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    recordingId,
    tag,
    isAutoGenerated,
    createdAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'recording_tags';
  @override
  VerificationContext validateIntegrity(
    Insertable<RecordingTag> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('recording_id')) {
      context.handle(
        _recordingIdMeta,
        recordingId.isAcceptableOrUnknown(
          data['recording_id']!,
          _recordingIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_recordingIdMeta);
    }
    if (data.containsKey('tag')) {
      context.handle(
        _tagMeta,
        tag.isAcceptableOrUnknown(data['tag']!, _tagMeta),
      );
    } else if (isInserting) {
      context.missing(_tagMeta);
    }
    if (data.containsKey('is_auto_generated')) {
      context.handle(
        _isAutoGeneratedMeta,
        isAutoGenerated.isAcceptableOrUnknown(
          data['is_auto_generated']!,
          _isAutoGeneratedMeta,
        ),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  RecordingTag map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return RecordingTag(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      recordingId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}recording_id'],
      )!,
      tag: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tag'],
      )!,
      isAutoGenerated: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}is_auto_generated'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $RecordingTagsTable createAlias(String alias) {
    return $RecordingTagsTable(attachedDatabase, alias);
  }
}

class RecordingTag extends DataClass implements Insertable<RecordingTag> {
  final int id;
  final String recordingId;
  final String tag;
  final bool isAutoGenerated;
  final DateTime createdAt;
  const RecordingTag({
    required this.id,
    required this.recordingId,
    required this.tag,
    required this.isAutoGenerated,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['recording_id'] = Variable<String>(recordingId);
    map['tag'] = Variable<String>(tag);
    map['is_auto_generated'] = Variable<bool>(isAutoGenerated);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  RecordingTagsCompanion toCompanion(bool nullToAbsent) {
    return RecordingTagsCompanion(
      id: Value(id),
      recordingId: Value(recordingId),
      tag: Value(tag),
      isAutoGenerated: Value(isAutoGenerated),
      createdAt: Value(createdAt),
    );
  }

  factory RecordingTag.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return RecordingTag(
      id: serializer.fromJson<int>(json['id']),
      recordingId: serializer.fromJson<String>(json['recordingId']),
      tag: serializer.fromJson<String>(json['tag']),
      isAutoGenerated: serializer.fromJson<bool>(json['isAutoGenerated']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'recordingId': serializer.toJson<String>(recordingId),
      'tag': serializer.toJson<String>(tag),
      'isAutoGenerated': serializer.toJson<bool>(isAutoGenerated),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  RecordingTag copyWith({
    int? id,
    String? recordingId,
    String? tag,
    bool? isAutoGenerated,
    DateTime? createdAt,
  }) => RecordingTag(
    id: id ?? this.id,
    recordingId: recordingId ?? this.recordingId,
    tag: tag ?? this.tag,
    isAutoGenerated: isAutoGenerated ?? this.isAutoGenerated,
    createdAt: createdAt ?? this.createdAt,
  );
  RecordingTag copyWithCompanion(RecordingTagsCompanion data) {
    return RecordingTag(
      id: data.id.present ? data.id.value : this.id,
      recordingId: data.recordingId.present
          ? data.recordingId.value
          : this.recordingId,
      tag: data.tag.present ? data.tag.value : this.tag,
      isAutoGenerated: data.isAutoGenerated.present
          ? data.isAutoGenerated.value
          : this.isAutoGenerated,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('RecordingTag(')
          ..write('id: $id, ')
          ..write('recordingId: $recordingId, ')
          ..write('tag: $tag, ')
          ..write('isAutoGenerated: $isAutoGenerated, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, recordingId, tag, isAutoGenerated, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RecordingTag &&
          other.id == this.id &&
          other.recordingId == this.recordingId &&
          other.tag == this.tag &&
          other.isAutoGenerated == this.isAutoGenerated &&
          other.createdAt == this.createdAt);
}

class RecordingTagsCompanion extends UpdateCompanion<RecordingTag> {
  final Value<int> id;
  final Value<String> recordingId;
  final Value<String> tag;
  final Value<bool> isAutoGenerated;
  final Value<DateTime> createdAt;
  const RecordingTagsCompanion({
    this.id = const Value.absent(),
    this.recordingId = const Value.absent(),
    this.tag = const Value.absent(),
    this.isAutoGenerated = const Value.absent(),
    this.createdAt = const Value.absent(),
  });
  RecordingTagsCompanion.insert({
    this.id = const Value.absent(),
    required String recordingId,
    required String tag,
    this.isAutoGenerated = const Value.absent(),
    this.createdAt = const Value.absent(),
  }) : recordingId = Value(recordingId),
       tag = Value(tag);
  static Insertable<RecordingTag> custom({
    Expression<int>? id,
    Expression<String>? recordingId,
    Expression<String>? tag,
    Expression<bool>? isAutoGenerated,
    Expression<DateTime>? createdAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (recordingId != null) 'recording_id': recordingId,
      if (tag != null) 'tag': tag,
      if (isAutoGenerated != null) 'is_auto_generated': isAutoGenerated,
      if (createdAt != null) 'created_at': createdAt,
    });
  }

  RecordingTagsCompanion copyWith({
    Value<int>? id,
    Value<String>? recordingId,
    Value<String>? tag,
    Value<bool>? isAutoGenerated,
    Value<DateTime>? createdAt,
  }) {
    return RecordingTagsCompanion(
      id: id ?? this.id,
      recordingId: recordingId ?? this.recordingId,
      tag: tag ?? this.tag,
      isAutoGenerated: isAutoGenerated ?? this.isAutoGenerated,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (recordingId.present) {
      map['recording_id'] = Variable<String>(recordingId.value);
    }
    if (tag.present) {
      map['tag'] = Variable<String>(tag.value);
    }
    if (isAutoGenerated.present) {
      map['is_auto_generated'] = Variable<bool>(isAutoGenerated.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RecordingTagsCompanion(')
          ..write('id: $id, ')
          ..write('recordingId: $recordingId, ')
          ..write('tag: $tag, ')
          ..write('isAutoGenerated: $isAutoGenerated, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }
}

class $LibraryThreadsTable extends LibraryThreads
    with TableInfo<$LibraryThreadsTable, LibraryThread> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LibraryThreadsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _scopeMeta = const VerificationMeta('scope');
  @override
  late final GeneratedColumn<String> scope = GeneratedColumn<String>(
    'scope',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _recordingIdsMeta = const VerificationMeta(
    'recordingIds',
  );
  @override
  late final GeneratedColumn<String> recordingIds = GeneratedColumn<String>(
    'recording_ids',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _scopeCountMeta = const VerificationMeta(
    'scopeCount',
  );
  @override
  late final GeneratedColumn<int> scopeCount = GeneratedColumn<int>(
    'scope_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _pickedMeta = const VerificationMeta('picked');
  @override
  late final GeneratedColumn<bool> picked = GeneratedColumn<bool>(
    'picked',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("picked" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _droppedPicksMeta = const VerificationMeta(
    'droppedPicks',
  );
  @override
  late final GeneratedColumn<int> droppedPicks = GeneratedColumn<int>(
    'dropped_picks',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _droppedForModelMeta = const VerificationMeta(
    'droppedForModel',
  );
  @override
  late final GeneratedColumn<String> droppedForModel = GeneratedColumn<String>(
    'dropped_for_model',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _droppedForCapTokensMeta =
      const VerificationMeta('droppedForCapTokens');
  @override
  late final GeneratedColumn<int> droppedForCapTokens = GeneratedColumn<int>(
    'dropped_for_cap_tokens',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    scope,
    recordingIds,
    scopeCount,
    picked,
    droppedPicks,
    droppedForModel,
    droppedForCapTokens,
    createdAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'library_threads';
  @override
  VerificationContext validateIntegrity(
    Insertable<LibraryThread> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('scope')) {
      context.handle(
        _scopeMeta,
        scope.isAcceptableOrUnknown(data['scope']!, _scopeMeta),
      );
    } else if (isInserting) {
      context.missing(_scopeMeta);
    }
    if (data.containsKey('recording_ids')) {
      context.handle(
        _recordingIdsMeta,
        recordingIds.isAcceptableOrUnknown(
          data['recording_ids']!,
          _recordingIdsMeta,
        ),
      );
    }
    if (data.containsKey('scope_count')) {
      context.handle(
        _scopeCountMeta,
        scopeCount.isAcceptableOrUnknown(data['scope_count']!, _scopeCountMeta),
      );
    }
    if (data.containsKey('picked')) {
      context.handle(
        _pickedMeta,
        picked.isAcceptableOrUnknown(data['picked']!, _pickedMeta),
      );
    }
    if (data.containsKey('dropped_picks')) {
      context.handle(
        _droppedPicksMeta,
        droppedPicks.isAcceptableOrUnknown(
          data['dropped_picks']!,
          _droppedPicksMeta,
        ),
      );
    }
    if (data.containsKey('dropped_for_model')) {
      context.handle(
        _droppedForModelMeta,
        droppedForModel.isAcceptableOrUnknown(
          data['dropped_for_model']!,
          _droppedForModelMeta,
        ),
      );
    }
    if (data.containsKey('dropped_for_cap_tokens')) {
      context.handle(
        _droppedForCapTokensMeta,
        droppedForCapTokens.isAcceptableOrUnknown(
          data['dropped_for_cap_tokens']!,
          _droppedForCapTokensMeta,
        ),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  LibraryThread map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LibraryThread(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      scope: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}scope'],
      )!,
      recordingIds: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}recording_ids'],
      ),
      scopeCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}scope_count'],
      )!,
      picked: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}picked'],
      )!,
      droppedPicks: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}dropped_picks'],
      )!,
      droppedForModel: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}dropped_for_model'],
      ),
      droppedForCapTokens: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}dropped_for_cap_tokens'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $LibraryThreadsTable createAlias(String alias) {
    return $LibraryThreadsTable(attachedDatabase, alias);
  }
}

class LibraryThread extends DataClass implements Insertable<LibraryThread> {
  final String id;

  /// `LibraryScope` JSON: where the user asked holo to look.
  final String scope;

  /// JSON array of the recording ids read for this thread; null until the
  /// first question was answered (a failed first try picks again on Retry).
  final String? recordingIds;

  /// How many transcribed recordings the scope held when holo picked.
  final int scopeCount;

  /// True when holo chose a few recordings from the scope (it was too big to
  /// read whole), false when it read all of them.
  final bool picked;

  /// Picks left out because, with the others, they didn't fit the model's
  /// input limit (LibraryAsk.fitPicks); 0 when every pick was read.
  final int droppedPicks;

  /// Which limit they went over, for the line that says so: the model id
  /// whose input limit was the smaller one, or else Ask's own limit in
  /// tokens (app.json maxPickTokens when asked). Both null when none was
  /// left out.
  final String? droppedForModel;
  final int? droppedForCapTokens;
  final DateTime createdAt;
  const LibraryThread({
    required this.id,
    required this.scope,
    this.recordingIds,
    required this.scopeCount,
    required this.picked,
    required this.droppedPicks,
    this.droppedForModel,
    this.droppedForCapTokens,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['scope'] = Variable<String>(scope);
    if (!nullToAbsent || recordingIds != null) {
      map['recording_ids'] = Variable<String>(recordingIds);
    }
    map['scope_count'] = Variable<int>(scopeCount);
    map['picked'] = Variable<bool>(picked);
    map['dropped_picks'] = Variable<int>(droppedPicks);
    if (!nullToAbsent || droppedForModel != null) {
      map['dropped_for_model'] = Variable<String>(droppedForModel);
    }
    if (!nullToAbsent || droppedForCapTokens != null) {
      map['dropped_for_cap_tokens'] = Variable<int>(droppedForCapTokens);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  LibraryThreadsCompanion toCompanion(bool nullToAbsent) {
    return LibraryThreadsCompanion(
      id: Value(id),
      scope: Value(scope),
      recordingIds: recordingIds == null && nullToAbsent
          ? const Value.absent()
          : Value(recordingIds),
      scopeCount: Value(scopeCount),
      picked: Value(picked),
      droppedPicks: Value(droppedPicks),
      droppedForModel: droppedForModel == null && nullToAbsent
          ? const Value.absent()
          : Value(droppedForModel),
      droppedForCapTokens: droppedForCapTokens == null && nullToAbsent
          ? const Value.absent()
          : Value(droppedForCapTokens),
      createdAt: Value(createdAt),
    );
  }

  factory LibraryThread.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LibraryThread(
      id: serializer.fromJson<String>(json['id']),
      scope: serializer.fromJson<String>(json['scope']),
      recordingIds: serializer.fromJson<String?>(json['recordingIds']),
      scopeCount: serializer.fromJson<int>(json['scopeCount']),
      picked: serializer.fromJson<bool>(json['picked']),
      droppedPicks: serializer.fromJson<int>(json['droppedPicks']),
      droppedForModel: serializer.fromJson<String?>(json['droppedForModel']),
      droppedForCapTokens: serializer.fromJson<int?>(
        json['droppedForCapTokens'],
      ),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'scope': serializer.toJson<String>(scope),
      'recordingIds': serializer.toJson<String?>(recordingIds),
      'scopeCount': serializer.toJson<int>(scopeCount),
      'picked': serializer.toJson<bool>(picked),
      'droppedPicks': serializer.toJson<int>(droppedPicks),
      'droppedForModel': serializer.toJson<String?>(droppedForModel),
      'droppedForCapTokens': serializer.toJson<int?>(droppedForCapTokens),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  LibraryThread copyWith({
    String? id,
    String? scope,
    Value<String?> recordingIds = const Value.absent(),
    int? scopeCount,
    bool? picked,
    int? droppedPicks,
    Value<String?> droppedForModel = const Value.absent(),
    Value<int?> droppedForCapTokens = const Value.absent(),
    DateTime? createdAt,
  }) => LibraryThread(
    id: id ?? this.id,
    scope: scope ?? this.scope,
    recordingIds: recordingIds.present ? recordingIds.value : this.recordingIds,
    scopeCount: scopeCount ?? this.scopeCount,
    picked: picked ?? this.picked,
    droppedPicks: droppedPicks ?? this.droppedPicks,
    droppedForModel: droppedForModel.present
        ? droppedForModel.value
        : this.droppedForModel,
    droppedForCapTokens: droppedForCapTokens.present
        ? droppedForCapTokens.value
        : this.droppedForCapTokens,
    createdAt: createdAt ?? this.createdAt,
  );
  LibraryThread copyWithCompanion(LibraryThreadsCompanion data) {
    return LibraryThread(
      id: data.id.present ? data.id.value : this.id,
      scope: data.scope.present ? data.scope.value : this.scope,
      recordingIds: data.recordingIds.present
          ? data.recordingIds.value
          : this.recordingIds,
      scopeCount: data.scopeCount.present
          ? data.scopeCount.value
          : this.scopeCount,
      picked: data.picked.present ? data.picked.value : this.picked,
      droppedPicks: data.droppedPicks.present
          ? data.droppedPicks.value
          : this.droppedPicks,
      droppedForModel: data.droppedForModel.present
          ? data.droppedForModel.value
          : this.droppedForModel,
      droppedForCapTokens: data.droppedForCapTokens.present
          ? data.droppedForCapTokens.value
          : this.droppedForCapTokens,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LibraryThread(')
          ..write('id: $id, ')
          ..write('scope: $scope, ')
          ..write('recordingIds: $recordingIds, ')
          ..write('scopeCount: $scopeCount, ')
          ..write('picked: $picked, ')
          ..write('droppedPicks: $droppedPicks, ')
          ..write('droppedForModel: $droppedForModel, ')
          ..write('droppedForCapTokens: $droppedForCapTokens, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    scope,
    recordingIds,
    scopeCount,
    picked,
    droppedPicks,
    droppedForModel,
    droppedForCapTokens,
    createdAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LibraryThread &&
          other.id == this.id &&
          other.scope == this.scope &&
          other.recordingIds == this.recordingIds &&
          other.scopeCount == this.scopeCount &&
          other.picked == this.picked &&
          other.droppedPicks == this.droppedPicks &&
          other.droppedForModel == this.droppedForModel &&
          other.droppedForCapTokens == this.droppedForCapTokens &&
          other.createdAt == this.createdAt);
}

class LibraryThreadsCompanion extends UpdateCompanion<LibraryThread> {
  final Value<String> id;
  final Value<String> scope;
  final Value<String?> recordingIds;
  final Value<int> scopeCount;
  final Value<bool> picked;
  final Value<int> droppedPicks;
  final Value<String?> droppedForModel;
  final Value<int?> droppedForCapTokens;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const LibraryThreadsCompanion({
    this.id = const Value.absent(),
    this.scope = const Value.absent(),
    this.recordingIds = const Value.absent(),
    this.scopeCount = const Value.absent(),
    this.picked = const Value.absent(),
    this.droppedPicks = const Value.absent(),
    this.droppedForModel = const Value.absent(),
    this.droppedForCapTokens = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LibraryThreadsCompanion.insert({
    required String id,
    required String scope,
    this.recordingIds = const Value.absent(),
    this.scopeCount = const Value.absent(),
    this.picked = const Value.absent(),
    this.droppedPicks = const Value.absent(),
    this.droppedForModel = const Value.absent(),
    this.droppedForCapTokens = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       scope = Value(scope);
  static Insertable<LibraryThread> custom({
    Expression<String>? id,
    Expression<String>? scope,
    Expression<String>? recordingIds,
    Expression<int>? scopeCount,
    Expression<bool>? picked,
    Expression<int>? droppedPicks,
    Expression<String>? droppedForModel,
    Expression<int>? droppedForCapTokens,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (scope != null) 'scope': scope,
      if (recordingIds != null) 'recording_ids': recordingIds,
      if (scopeCount != null) 'scope_count': scopeCount,
      if (picked != null) 'picked': picked,
      if (droppedPicks != null) 'dropped_picks': droppedPicks,
      if (droppedForModel != null) 'dropped_for_model': droppedForModel,
      if (droppedForCapTokens != null)
        'dropped_for_cap_tokens': droppedForCapTokens,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LibraryThreadsCompanion copyWith({
    Value<String>? id,
    Value<String>? scope,
    Value<String?>? recordingIds,
    Value<int>? scopeCount,
    Value<bool>? picked,
    Value<int>? droppedPicks,
    Value<String?>? droppedForModel,
    Value<int?>? droppedForCapTokens,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return LibraryThreadsCompanion(
      id: id ?? this.id,
      scope: scope ?? this.scope,
      recordingIds: recordingIds ?? this.recordingIds,
      scopeCount: scopeCount ?? this.scopeCount,
      picked: picked ?? this.picked,
      droppedPicks: droppedPicks ?? this.droppedPicks,
      droppedForModel: droppedForModel ?? this.droppedForModel,
      droppedForCapTokens: droppedForCapTokens ?? this.droppedForCapTokens,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (scope.present) {
      map['scope'] = Variable<String>(scope.value);
    }
    if (recordingIds.present) {
      map['recording_ids'] = Variable<String>(recordingIds.value);
    }
    if (scopeCount.present) {
      map['scope_count'] = Variable<int>(scopeCount.value);
    }
    if (picked.present) {
      map['picked'] = Variable<bool>(picked.value);
    }
    if (droppedPicks.present) {
      map['dropped_picks'] = Variable<int>(droppedPicks.value);
    }
    if (droppedForModel.present) {
      map['dropped_for_model'] = Variable<String>(droppedForModel.value);
    }
    if (droppedForCapTokens.present) {
      map['dropped_for_cap_tokens'] = Variable<int>(droppedForCapTokens.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LibraryThreadsCompanion(')
          ..write('id: $id, ')
          ..write('scope: $scope, ')
          ..write('recordingIds: $recordingIds, ')
          ..write('scopeCount: $scopeCount, ')
          ..write('picked: $picked, ')
          ..write('droppedPicks: $droppedPicks, ')
          ..write('droppedForModel: $droppedForModel, ')
          ..write('droppedForCapTokens: $droppedForCapTokens, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $LibraryMessagesTable extends LibraryMessages
    with TableInfo<$LibraryMessagesTable, LibraryMessage> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LibraryMessagesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _threadIdMeta = const VerificationMeta(
    'threadId',
  );
  @override
  late final GeneratedColumn<String> threadId = GeneratedColumn<String>(
    'thread_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _roleMeta = const VerificationMeta('role');
  @override
  late final GeneratedColumn<String> role = GeneratedColumn<String>(
    'role',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _contentMeta = const VerificationMeta(
    'content',
  );
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
    'content',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _modelMeta = const VerificationMeta('model');
  @override
  late final GeneratedColumn<String> model = GeneratedColumn<String>(
    'model',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  static const VerificationMeta _costUsdMeta = const VerificationMeta(
    'costUsd',
  );
  @override
  late final GeneratedColumn<double> costUsd = GeneratedColumn<double>(
    'cost_usd',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sourcesMeta = const VerificationMeta(
    'sources',
  );
  @override
  late final GeneratedColumn<String> sources = GeneratedColumn<String>(
    'sources',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _stoppedMeta = const VerificationMeta(
    'stopped',
  );
  @override
  late final GeneratedColumn<bool> stopped = GeneratedColumn<bool>(
    'stopped',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("stopped" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _lookedInMeta = const VerificationMeta(
    'lookedIn',
  );
  @override
  late final GeneratedColumn<int> lookedIn = GeneratedColumn<int>(
    'looked_in',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    threadId,
    role,
    content,
    model,
    createdAt,
    costUsd,
    sources,
    stopped,
    lookedIn,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'library_messages';
  @override
  VerificationContext validateIntegrity(
    Insertable<LibraryMessage> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('thread_id')) {
      context.handle(
        _threadIdMeta,
        threadId.isAcceptableOrUnknown(data['thread_id']!, _threadIdMeta),
      );
    } else if (isInserting) {
      context.missing(_threadIdMeta);
    }
    if (data.containsKey('role')) {
      context.handle(
        _roleMeta,
        role.isAcceptableOrUnknown(data['role']!, _roleMeta),
      );
    } else if (isInserting) {
      context.missing(_roleMeta);
    }
    if (data.containsKey('content')) {
      context.handle(
        _contentMeta,
        content.isAcceptableOrUnknown(data['content']!, _contentMeta),
      );
    } else if (isInserting) {
      context.missing(_contentMeta);
    }
    if (data.containsKey('model')) {
      context.handle(
        _modelMeta,
        model.isAcceptableOrUnknown(data['model']!, _modelMeta),
      );
    } else if (isInserting) {
      context.missing(_modelMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    if (data.containsKey('cost_usd')) {
      context.handle(
        _costUsdMeta,
        costUsd.isAcceptableOrUnknown(data['cost_usd']!, _costUsdMeta),
      );
    }
    if (data.containsKey('sources')) {
      context.handle(
        _sourcesMeta,
        sources.isAcceptableOrUnknown(data['sources']!, _sourcesMeta),
      );
    }
    if (data.containsKey('stopped')) {
      context.handle(
        _stoppedMeta,
        stopped.isAcceptableOrUnknown(data['stopped']!, _stoppedMeta),
      );
    }
    if (data.containsKey('looked_in')) {
      context.handle(
        _lookedInMeta,
        lookedIn.isAcceptableOrUnknown(data['looked_in']!, _lookedInMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  LibraryMessage map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LibraryMessage(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      threadId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}thread_id'],
      )!,
      role: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}role'],
      )!,
      content: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}content'],
      )!,
      model: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}model'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      costUsd: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}cost_usd'],
      ),
      sources: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sources'],
      ),
      stopped: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}stopped'],
      )!,
      lookedIn: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}looked_in'],
      ),
    );
  }

  @override
  $LibraryMessagesTable createAlias(String alias) {
    return $LibraryMessagesTable(attachedDatabase, alias);
  }
}

class LibraryMessage extends DataClass implements Insertable<LibraryMessage> {
  final String id;
  final String threadId;
  final String role;
  final String content;
  final String model;
  final DateTime createdAt;
  final double? costUsd;

  /// JSON array of `{"r": recordingId, "s": segmentId}` the answer cites.
  final String? sources;
  final bool stopped;

  /// v8: how many recordings this answer read ("Looked in 3 of 48"), kept so
  /// the note doesn't change when a recording is deleted later. Null on
  /// questions, and on answers saved by v7 test builds.
  final int? lookedIn;
  const LibraryMessage({
    required this.id,
    required this.threadId,
    required this.role,
    required this.content,
    required this.model,
    required this.createdAt,
    this.costUsd,
    this.sources,
    required this.stopped,
    this.lookedIn,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['thread_id'] = Variable<String>(threadId);
    map['role'] = Variable<String>(role);
    map['content'] = Variable<String>(content);
    map['model'] = Variable<String>(model);
    map['created_at'] = Variable<DateTime>(createdAt);
    if (!nullToAbsent || costUsd != null) {
      map['cost_usd'] = Variable<double>(costUsd);
    }
    if (!nullToAbsent || sources != null) {
      map['sources'] = Variable<String>(sources);
    }
    map['stopped'] = Variable<bool>(stopped);
    if (!nullToAbsent || lookedIn != null) {
      map['looked_in'] = Variable<int>(lookedIn);
    }
    return map;
  }

  LibraryMessagesCompanion toCompanion(bool nullToAbsent) {
    return LibraryMessagesCompanion(
      id: Value(id),
      threadId: Value(threadId),
      role: Value(role),
      content: Value(content),
      model: Value(model),
      createdAt: Value(createdAt),
      costUsd: costUsd == null && nullToAbsent
          ? const Value.absent()
          : Value(costUsd),
      sources: sources == null && nullToAbsent
          ? const Value.absent()
          : Value(sources),
      stopped: Value(stopped),
      lookedIn: lookedIn == null && nullToAbsent
          ? const Value.absent()
          : Value(lookedIn),
    );
  }

  factory LibraryMessage.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LibraryMessage(
      id: serializer.fromJson<String>(json['id']),
      threadId: serializer.fromJson<String>(json['threadId']),
      role: serializer.fromJson<String>(json['role']),
      content: serializer.fromJson<String>(json['content']),
      model: serializer.fromJson<String>(json['model']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      costUsd: serializer.fromJson<double?>(json['costUsd']),
      sources: serializer.fromJson<String?>(json['sources']),
      stopped: serializer.fromJson<bool>(json['stopped']),
      lookedIn: serializer.fromJson<int?>(json['lookedIn']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'threadId': serializer.toJson<String>(threadId),
      'role': serializer.toJson<String>(role),
      'content': serializer.toJson<String>(content),
      'model': serializer.toJson<String>(model),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'costUsd': serializer.toJson<double?>(costUsd),
      'sources': serializer.toJson<String?>(sources),
      'stopped': serializer.toJson<bool>(stopped),
      'lookedIn': serializer.toJson<int?>(lookedIn),
    };
  }

  LibraryMessage copyWith({
    String? id,
    String? threadId,
    String? role,
    String? content,
    String? model,
    DateTime? createdAt,
    Value<double?> costUsd = const Value.absent(),
    Value<String?> sources = const Value.absent(),
    bool? stopped,
    Value<int?> lookedIn = const Value.absent(),
  }) => LibraryMessage(
    id: id ?? this.id,
    threadId: threadId ?? this.threadId,
    role: role ?? this.role,
    content: content ?? this.content,
    model: model ?? this.model,
    createdAt: createdAt ?? this.createdAt,
    costUsd: costUsd.present ? costUsd.value : this.costUsd,
    sources: sources.present ? sources.value : this.sources,
    stopped: stopped ?? this.stopped,
    lookedIn: lookedIn.present ? lookedIn.value : this.lookedIn,
  );
  LibraryMessage copyWithCompanion(LibraryMessagesCompanion data) {
    return LibraryMessage(
      id: data.id.present ? data.id.value : this.id,
      threadId: data.threadId.present ? data.threadId.value : this.threadId,
      role: data.role.present ? data.role.value : this.role,
      content: data.content.present ? data.content.value : this.content,
      model: data.model.present ? data.model.value : this.model,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      costUsd: data.costUsd.present ? data.costUsd.value : this.costUsd,
      sources: data.sources.present ? data.sources.value : this.sources,
      stopped: data.stopped.present ? data.stopped.value : this.stopped,
      lookedIn: data.lookedIn.present ? data.lookedIn.value : this.lookedIn,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LibraryMessage(')
          ..write('id: $id, ')
          ..write('threadId: $threadId, ')
          ..write('role: $role, ')
          ..write('content: $content, ')
          ..write('model: $model, ')
          ..write('createdAt: $createdAt, ')
          ..write('costUsd: $costUsd, ')
          ..write('sources: $sources, ')
          ..write('stopped: $stopped, ')
          ..write('lookedIn: $lookedIn')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    threadId,
    role,
    content,
    model,
    createdAt,
    costUsd,
    sources,
    stopped,
    lookedIn,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LibraryMessage &&
          other.id == this.id &&
          other.threadId == this.threadId &&
          other.role == this.role &&
          other.content == this.content &&
          other.model == this.model &&
          other.createdAt == this.createdAt &&
          other.costUsd == this.costUsd &&
          other.sources == this.sources &&
          other.stopped == this.stopped &&
          other.lookedIn == this.lookedIn);
}

class LibraryMessagesCompanion extends UpdateCompanion<LibraryMessage> {
  final Value<String> id;
  final Value<String> threadId;
  final Value<String> role;
  final Value<String> content;
  final Value<String> model;
  final Value<DateTime> createdAt;
  final Value<double?> costUsd;
  final Value<String?> sources;
  final Value<bool> stopped;
  final Value<int?> lookedIn;
  final Value<int> rowid;
  const LibraryMessagesCompanion({
    this.id = const Value.absent(),
    this.threadId = const Value.absent(),
    this.role = const Value.absent(),
    this.content = const Value.absent(),
    this.model = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.costUsd = const Value.absent(),
    this.sources = const Value.absent(),
    this.stopped = const Value.absent(),
    this.lookedIn = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LibraryMessagesCompanion.insert({
    required String id,
    required String threadId,
    required String role,
    required String content,
    required String model,
    this.createdAt = const Value.absent(),
    this.costUsd = const Value.absent(),
    this.sources = const Value.absent(),
    this.stopped = const Value.absent(),
    this.lookedIn = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       threadId = Value(threadId),
       role = Value(role),
       content = Value(content),
       model = Value(model);
  static Insertable<LibraryMessage> custom({
    Expression<String>? id,
    Expression<String>? threadId,
    Expression<String>? role,
    Expression<String>? content,
    Expression<String>? model,
    Expression<DateTime>? createdAt,
    Expression<double>? costUsd,
    Expression<String>? sources,
    Expression<bool>? stopped,
    Expression<int>? lookedIn,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (threadId != null) 'thread_id': threadId,
      if (role != null) 'role': role,
      if (content != null) 'content': content,
      if (model != null) 'model': model,
      if (createdAt != null) 'created_at': createdAt,
      if (costUsd != null) 'cost_usd': costUsd,
      if (sources != null) 'sources': sources,
      if (stopped != null) 'stopped': stopped,
      if (lookedIn != null) 'looked_in': lookedIn,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LibraryMessagesCompanion copyWith({
    Value<String>? id,
    Value<String>? threadId,
    Value<String>? role,
    Value<String>? content,
    Value<String>? model,
    Value<DateTime>? createdAt,
    Value<double?>? costUsd,
    Value<String?>? sources,
    Value<bool>? stopped,
    Value<int?>? lookedIn,
    Value<int>? rowid,
  }) {
    return LibraryMessagesCompanion(
      id: id ?? this.id,
      threadId: threadId ?? this.threadId,
      role: role ?? this.role,
      content: content ?? this.content,
      model: model ?? this.model,
      createdAt: createdAt ?? this.createdAt,
      costUsd: costUsd ?? this.costUsd,
      sources: sources ?? this.sources,
      stopped: stopped ?? this.stopped,
      lookedIn: lookedIn ?? this.lookedIn,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (threadId.present) {
      map['thread_id'] = Variable<String>(threadId.value);
    }
    if (role.present) {
      map['role'] = Variable<String>(role.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (model.present) {
      map['model'] = Variable<String>(model.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (costUsd.present) {
      map['cost_usd'] = Variable<double>(costUsd.value);
    }
    if (sources.present) {
      map['sources'] = Variable<String>(sources.value);
    }
    if (stopped.present) {
      map['stopped'] = Variable<bool>(stopped.value);
    }
    if (lookedIn.present) {
      map['looked_in'] = Variable<int>(lookedIn.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LibraryMessagesCompanion(')
          ..write('id: $id, ')
          ..write('threadId: $threadId, ')
          ..write('role: $role, ')
          ..write('content: $content, ')
          ..write('model: $model, ')
          ..write('createdAt: $createdAt, ')
          ..write('costUsd: $costUsd, ')
          ..write('sources: $sources, ')
          ..write('stopped: $stopped, ')
          ..write('lookedIn: $lookedIn, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $VoiceProfilesTable extends VoiceProfiles
    with TableInfo<$VoiceProfilesTable, VoiceProfile> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $VoiceProfilesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _colorIndexMeta = const VerificationMeta(
    'colorIndex',
  );
  @override
  late final GeneratedColumn<int> colorIndex = GeneratedColumn<int>(
    'color_index',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _sortOrderMeta = const VerificationMeta(
    'sortOrder',
  );
  @override
  late final GeneratedColumn<int> sortOrder = GeneratedColumn<int>(
    'sort_order',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    name,
    colorIndex,
    sortOrder,
    createdAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'voice_profiles';
  @override
  VerificationContext validateIntegrity(
    Insertable<VoiceProfile> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('color_index')) {
      context.handle(
        _colorIndexMeta,
        colorIndex.isAcceptableOrUnknown(data['color_index']!, _colorIndexMeta),
      );
    }
    if (data.containsKey('sort_order')) {
      context.handle(
        _sortOrderMeta,
        sortOrder.isAcceptableOrUnknown(data['sort_order']!, _sortOrderMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  VoiceProfile map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return VoiceProfile(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      colorIndex: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}color_index'],
      )!,
      sortOrder: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}sort_order'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $VoiceProfilesTable createAlias(String alias) {
    return $VoiceProfilesTable(attachedDatabase, alias);
  }
}

class VoiceProfile extends DataClass implements Insertable<VoiceProfile> {
  final String id;
  final String name;

  /// The speaker colour, `--spk-0` … `--spk-7`.
  final int colorIndex;
  final int sortOrder;
  final DateTime createdAt;
  const VoiceProfile({
    required this.id,
    required this.name,
    required this.colorIndex,
    required this.sortOrder,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['color_index'] = Variable<int>(colorIndex);
    map['sort_order'] = Variable<int>(sortOrder);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  VoiceProfilesCompanion toCompanion(bool nullToAbsent) {
    return VoiceProfilesCompanion(
      id: Value(id),
      name: Value(name),
      colorIndex: Value(colorIndex),
      sortOrder: Value(sortOrder),
      createdAt: Value(createdAt),
    );
  }

  factory VoiceProfile.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return VoiceProfile(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      colorIndex: serializer.fromJson<int>(json['colorIndex']),
      sortOrder: serializer.fromJson<int>(json['sortOrder']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'colorIndex': serializer.toJson<int>(colorIndex),
      'sortOrder': serializer.toJson<int>(sortOrder),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  VoiceProfile copyWith({
    String? id,
    String? name,
    int? colorIndex,
    int? sortOrder,
    DateTime? createdAt,
  }) => VoiceProfile(
    id: id ?? this.id,
    name: name ?? this.name,
    colorIndex: colorIndex ?? this.colorIndex,
    sortOrder: sortOrder ?? this.sortOrder,
    createdAt: createdAt ?? this.createdAt,
  );
  VoiceProfile copyWithCompanion(VoiceProfilesCompanion data) {
    return VoiceProfile(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      colorIndex: data.colorIndex.present
          ? data.colorIndex.value
          : this.colorIndex,
      sortOrder: data.sortOrder.present ? data.sortOrder.value : this.sortOrder,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('VoiceProfile(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('colorIndex: $colorIndex, ')
          ..write('sortOrder: $sortOrder, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, name, colorIndex, sortOrder, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is VoiceProfile &&
          other.id == this.id &&
          other.name == this.name &&
          other.colorIndex == this.colorIndex &&
          other.sortOrder == this.sortOrder &&
          other.createdAt == this.createdAt);
}

class VoiceProfilesCompanion extends UpdateCompanion<VoiceProfile> {
  final Value<String> id;
  final Value<String> name;
  final Value<int> colorIndex;
  final Value<int> sortOrder;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const VoiceProfilesCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.colorIndex = const Value.absent(),
    this.sortOrder = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  VoiceProfilesCompanion.insert({
    required String id,
    required String name,
    this.colorIndex = const Value.absent(),
    this.sortOrder = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name);
  static Insertable<VoiceProfile> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<int>? colorIndex,
    Expression<int>? sortOrder,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (colorIndex != null) 'color_index': colorIndex,
      if (sortOrder != null) 'sort_order': sortOrder,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  VoiceProfilesCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<int>? colorIndex,
    Value<int>? sortOrder,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return VoiceProfilesCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      colorIndex: colorIndex ?? this.colorIndex,
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (colorIndex.present) {
      map['color_index'] = Variable<int>(colorIndex.value);
    }
    if (sortOrder.present) {
      map['sort_order'] = Variable<int>(sortOrder.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('VoiceProfilesCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('colorIndex: $colorIndex, ')
          ..write('sortOrder: $sortOrder, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $VoiceProfileClipsTable extends VoiceProfileClips
    with TableInfo<$VoiceProfileClipsTable, ProfileClip> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $VoiceProfileClipsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _profileIdMeta = const VerificationMeta(
    'profileId',
  );
  @override
  late final GeneratedColumn<String> profileId = GeneratedColumn<String>(
    'profile_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _fileNameMeta = const VerificationMeta(
    'fileName',
  );
  @override
  late final GeneratedColumn<String> fileName = GeneratedColumn<String>(
    'file_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _durationMsMeta = const VerificationMeta(
    'durationMs',
  );
  @override
  late final GeneratedColumn<int> durationMs = GeneratedColumn<int>(
    'duration_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  late final GeneratedColumnWithTypeConverter<VoiceClipSource, String> source =
      GeneratedColumn<String>(
        'source',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: true,
      ).withConverter<VoiceClipSource>(
        $VoiceProfileClipsTable.$convertersource,
      );
  static const VerificationMeta _recordingIdMeta = const VerificationMeta(
    'recordingId',
  );
  @override
  late final GeneratedColumn<String> recordingId = GeneratedColumn<String>(
    'recording_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sourceTitleMeta = const VerificationMeta(
    'sourceTitle',
  );
  @override
  late final GeneratedColumn<String> sourceTitle = GeneratedColumn<String>(
    'source_title',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sourceStartMsMeta = const VerificationMeta(
    'sourceStartMs',
  );
  @override
  late final GeneratedColumn<int> sourceStartMs = GeneratedColumn<int>(
    'source_start_ms',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _orderIndexMeta = const VerificationMeta(
    'orderIndex',
  );
  @override
  late final GeneratedColumn<int> orderIndex = GeneratedColumn<int>(
    'order_index',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    profileId,
    fileName,
    durationMs,
    source,
    recordingId,
    sourceTitle,
    sourceStartMs,
    orderIndex,
    createdAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'voice_profile_clips';
  @override
  VerificationContext validateIntegrity(
    Insertable<ProfileClip> instance, {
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
    if (data.containsKey('file_name')) {
      context.handle(
        _fileNameMeta,
        fileName.isAcceptableOrUnknown(data['file_name']!, _fileNameMeta),
      );
    } else if (isInserting) {
      context.missing(_fileNameMeta);
    }
    if (data.containsKey('duration_ms')) {
      context.handle(
        _durationMsMeta,
        durationMs.isAcceptableOrUnknown(data['duration_ms']!, _durationMsMeta),
      );
    } else if (isInserting) {
      context.missing(_durationMsMeta);
    }
    if (data.containsKey('recording_id')) {
      context.handle(
        _recordingIdMeta,
        recordingId.isAcceptableOrUnknown(
          data['recording_id']!,
          _recordingIdMeta,
        ),
      );
    }
    if (data.containsKey('source_title')) {
      context.handle(
        _sourceTitleMeta,
        sourceTitle.isAcceptableOrUnknown(
          data['source_title']!,
          _sourceTitleMeta,
        ),
      );
    }
    if (data.containsKey('source_start_ms')) {
      context.handle(
        _sourceStartMsMeta,
        sourceStartMs.isAcceptableOrUnknown(
          data['source_start_ms']!,
          _sourceStartMsMeta,
        ),
      );
    }
    if (data.containsKey('order_index')) {
      context.handle(
        _orderIndexMeta,
        orderIndex.isAcceptableOrUnknown(data['order_index']!, _orderIndexMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ProfileClip map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ProfileClip(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      profileId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}profile_id'],
      )!,
      fileName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}file_name'],
      )!,
      durationMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_ms'],
      )!,
      source: $VoiceProfileClipsTable.$convertersource.fromSql(
        attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}source'],
        )!,
      ),
      recordingId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}recording_id'],
      ),
      sourceTitle: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_title'],
      ),
      sourceStartMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}source_start_ms'],
      ),
      orderIndex: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}order_index'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $VoiceProfileClipsTable createAlias(String alias) {
    return $VoiceProfileClipsTable(attachedDatabase, alias);
  }

  static JsonTypeConverter2<VoiceClipSource, String, String> $convertersource =
      const EnumNameConverter<VoiceClipSource>(VoiceClipSource.values);
}

class ProfileClip extends DataClass implements Insertable<ProfileClip> {
  final String id;
  final String profileId;

  /// `<profileId>/<clipId>.m4a`, relative to `<app documents>/voices`.
  final String fileName;
  final int durationMs;
  final VoiceClipSource source;
  final String? recordingId;

  /// The recording's title (or the imported file's name) when it was saved.
  final String? sourceTitle;
  final int? sourceStartMs;
  final int orderIndex;
  final DateTime createdAt;
  const ProfileClip({
    required this.id,
    required this.profileId,
    required this.fileName,
    required this.durationMs,
    required this.source,
    this.recordingId,
    this.sourceTitle,
    this.sourceStartMs,
    required this.orderIndex,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['profile_id'] = Variable<String>(profileId);
    map['file_name'] = Variable<String>(fileName);
    map['duration_ms'] = Variable<int>(durationMs);
    {
      map['source'] = Variable<String>(
        $VoiceProfileClipsTable.$convertersource.toSql(source),
      );
    }
    if (!nullToAbsent || recordingId != null) {
      map['recording_id'] = Variable<String>(recordingId);
    }
    if (!nullToAbsent || sourceTitle != null) {
      map['source_title'] = Variable<String>(sourceTitle);
    }
    if (!nullToAbsent || sourceStartMs != null) {
      map['source_start_ms'] = Variable<int>(sourceStartMs);
    }
    map['order_index'] = Variable<int>(orderIndex);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  VoiceProfileClipsCompanion toCompanion(bool nullToAbsent) {
    return VoiceProfileClipsCompanion(
      id: Value(id),
      profileId: Value(profileId),
      fileName: Value(fileName),
      durationMs: Value(durationMs),
      source: Value(source),
      recordingId: recordingId == null && nullToAbsent
          ? const Value.absent()
          : Value(recordingId),
      sourceTitle: sourceTitle == null && nullToAbsent
          ? const Value.absent()
          : Value(sourceTitle),
      sourceStartMs: sourceStartMs == null && nullToAbsent
          ? const Value.absent()
          : Value(sourceStartMs),
      orderIndex: Value(orderIndex),
      createdAt: Value(createdAt),
    );
  }

  factory ProfileClip.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ProfileClip(
      id: serializer.fromJson<String>(json['id']),
      profileId: serializer.fromJson<String>(json['profileId']),
      fileName: serializer.fromJson<String>(json['fileName']),
      durationMs: serializer.fromJson<int>(json['durationMs']),
      source: $VoiceProfileClipsTable.$convertersource.fromJson(
        serializer.fromJson<String>(json['source']),
      ),
      recordingId: serializer.fromJson<String?>(json['recordingId']),
      sourceTitle: serializer.fromJson<String?>(json['sourceTitle']),
      sourceStartMs: serializer.fromJson<int?>(json['sourceStartMs']),
      orderIndex: serializer.fromJson<int>(json['orderIndex']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'profileId': serializer.toJson<String>(profileId),
      'fileName': serializer.toJson<String>(fileName),
      'durationMs': serializer.toJson<int>(durationMs),
      'source': serializer.toJson<String>(
        $VoiceProfileClipsTable.$convertersource.toJson(source),
      ),
      'recordingId': serializer.toJson<String?>(recordingId),
      'sourceTitle': serializer.toJson<String?>(sourceTitle),
      'sourceStartMs': serializer.toJson<int?>(sourceStartMs),
      'orderIndex': serializer.toJson<int>(orderIndex),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  ProfileClip copyWith({
    String? id,
    String? profileId,
    String? fileName,
    int? durationMs,
    VoiceClipSource? source,
    Value<String?> recordingId = const Value.absent(),
    Value<String?> sourceTitle = const Value.absent(),
    Value<int?> sourceStartMs = const Value.absent(),
    int? orderIndex,
    DateTime? createdAt,
  }) => ProfileClip(
    id: id ?? this.id,
    profileId: profileId ?? this.profileId,
    fileName: fileName ?? this.fileName,
    durationMs: durationMs ?? this.durationMs,
    source: source ?? this.source,
    recordingId: recordingId.present ? recordingId.value : this.recordingId,
    sourceTitle: sourceTitle.present ? sourceTitle.value : this.sourceTitle,
    sourceStartMs: sourceStartMs.present
        ? sourceStartMs.value
        : this.sourceStartMs,
    orderIndex: orderIndex ?? this.orderIndex,
    createdAt: createdAt ?? this.createdAt,
  );
  ProfileClip copyWithCompanion(VoiceProfileClipsCompanion data) {
    return ProfileClip(
      id: data.id.present ? data.id.value : this.id,
      profileId: data.profileId.present ? data.profileId.value : this.profileId,
      fileName: data.fileName.present ? data.fileName.value : this.fileName,
      durationMs: data.durationMs.present
          ? data.durationMs.value
          : this.durationMs,
      source: data.source.present ? data.source.value : this.source,
      recordingId: data.recordingId.present
          ? data.recordingId.value
          : this.recordingId,
      sourceTitle: data.sourceTitle.present
          ? data.sourceTitle.value
          : this.sourceTitle,
      sourceStartMs: data.sourceStartMs.present
          ? data.sourceStartMs.value
          : this.sourceStartMs,
      orderIndex: data.orderIndex.present
          ? data.orderIndex.value
          : this.orderIndex,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ProfileClip(')
          ..write('id: $id, ')
          ..write('profileId: $profileId, ')
          ..write('fileName: $fileName, ')
          ..write('durationMs: $durationMs, ')
          ..write('source: $source, ')
          ..write('recordingId: $recordingId, ')
          ..write('sourceTitle: $sourceTitle, ')
          ..write('sourceStartMs: $sourceStartMs, ')
          ..write('orderIndex: $orderIndex, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    profileId,
    fileName,
    durationMs,
    source,
    recordingId,
    sourceTitle,
    sourceStartMs,
    orderIndex,
    createdAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ProfileClip &&
          other.id == this.id &&
          other.profileId == this.profileId &&
          other.fileName == this.fileName &&
          other.durationMs == this.durationMs &&
          other.source == this.source &&
          other.recordingId == this.recordingId &&
          other.sourceTitle == this.sourceTitle &&
          other.sourceStartMs == this.sourceStartMs &&
          other.orderIndex == this.orderIndex &&
          other.createdAt == this.createdAt);
}

class VoiceProfileClipsCompanion extends UpdateCompanion<ProfileClip> {
  final Value<String> id;
  final Value<String> profileId;
  final Value<String> fileName;
  final Value<int> durationMs;
  final Value<VoiceClipSource> source;
  final Value<String?> recordingId;
  final Value<String?> sourceTitle;
  final Value<int?> sourceStartMs;
  final Value<int> orderIndex;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const VoiceProfileClipsCompanion({
    this.id = const Value.absent(),
    this.profileId = const Value.absent(),
    this.fileName = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.source = const Value.absent(),
    this.recordingId = const Value.absent(),
    this.sourceTitle = const Value.absent(),
    this.sourceStartMs = const Value.absent(),
    this.orderIndex = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  VoiceProfileClipsCompanion.insert({
    required String id,
    required String profileId,
    required String fileName,
    required int durationMs,
    required VoiceClipSource source,
    this.recordingId = const Value.absent(),
    this.sourceTitle = const Value.absent(),
    this.sourceStartMs = const Value.absent(),
    this.orderIndex = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       profileId = Value(profileId),
       fileName = Value(fileName),
       durationMs = Value(durationMs),
       source = Value(source);
  static Insertable<ProfileClip> custom({
    Expression<String>? id,
    Expression<String>? profileId,
    Expression<String>? fileName,
    Expression<int>? durationMs,
    Expression<String>? source,
    Expression<String>? recordingId,
    Expression<String>? sourceTitle,
    Expression<int>? sourceStartMs,
    Expression<int>? orderIndex,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (profileId != null) 'profile_id': profileId,
      if (fileName != null) 'file_name': fileName,
      if (durationMs != null) 'duration_ms': durationMs,
      if (source != null) 'source': source,
      if (recordingId != null) 'recording_id': recordingId,
      if (sourceTitle != null) 'source_title': sourceTitle,
      if (sourceStartMs != null) 'source_start_ms': sourceStartMs,
      if (orderIndex != null) 'order_index': orderIndex,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  VoiceProfileClipsCompanion copyWith({
    Value<String>? id,
    Value<String>? profileId,
    Value<String>? fileName,
    Value<int>? durationMs,
    Value<VoiceClipSource>? source,
    Value<String?>? recordingId,
    Value<String?>? sourceTitle,
    Value<int?>? sourceStartMs,
    Value<int>? orderIndex,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return VoiceProfileClipsCompanion(
      id: id ?? this.id,
      profileId: profileId ?? this.profileId,
      fileName: fileName ?? this.fileName,
      durationMs: durationMs ?? this.durationMs,
      source: source ?? this.source,
      recordingId: recordingId ?? this.recordingId,
      sourceTitle: sourceTitle ?? this.sourceTitle,
      sourceStartMs: sourceStartMs ?? this.sourceStartMs,
      orderIndex: orderIndex ?? this.orderIndex,
      createdAt: createdAt ?? this.createdAt,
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
    if (fileName.present) {
      map['file_name'] = Variable<String>(fileName.value);
    }
    if (durationMs.present) {
      map['duration_ms'] = Variable<int>(durationMs.value);
    }
    if (source.present) {
      map['source'] = Variable<String>(
        $VoiceProfileClipsTable.$convertersource.toSql(source.value),
      );
    }
    if (recordingId.present) {
      map['recording_id'] = Variable<String>(recordingId.value);
    }
    if (sourceTitle.present) {
      map['source_title'] = Variable<String>(sourceTitle.value);
    }
    if (sourceStartMs.present) {
      map['source_start_ms'] = Variable<int>(sourceStartMs.value);
    }
    if (orderIndex.present) {
      map['order_index'] = Variable<int>(orderIndex.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('VoiceProfileClipsCompanion(')
          ..write('id: $id, ')
          ..write('profileId: $profileId, ')
          ..write('fileName: $fileName, ')
          ..write('durationMs: $durationMs, ')
          ..write('source: $source, ')
          ..write('recordingId: $recordingId, ')
          ..write('sourceTitle: $sourceTitle, ')
          ..write('sourceStartMs: $sourceStartMs, ')
          ..write('orderIndex: $orderIndex, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $HeldTranscriptsTable extends HeldTranscripts
    with TableInfo<$HeldTranscriptsTable, HeldTranscript> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HeldTranscriptsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _recordingIdMeta = const VerificationMeta(
    'recordingId',
  );
  @override
  late final GeneratedColumn<String> recordingId = GeneratedColumn<String>(
    'recording_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _heldMeta = const VerificationMeta('held');
  @override
  late final GeneratedColumn<String> held = GeneratedColumn<String>(
    'held',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [recordingId, held, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'held_transcripts';
  @override
  VerificationContext validateIntegrity(
    Insertable<HeldTranscript> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('recording_id')) {
      context.handle(
        _recordingIdMeta,
        recordingId.isAcceptableOrUnknown(
          data['recording_id']!,
          _recordingIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_recordingIdMeta);
    }
    if (data.containsKey('held')) {
      context.handle(
        _heldMeta,
        held.isAcceptableOrUnknown(data['held']!, _heldMeta),
      );
    } else if (isInserting) {
      context.missing(_heldMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {recordingId};
  @override
  HeldTranscript map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HeldTranscript(
      recordingId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}recording_id'],
      )!,
      held: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}held'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $HeldTranscriptsTable createAlias(String alias) {
    return $HeldTranscriptsTable(attachedDatabase, alias);
  }
}

class HeldTranscript extends DataClass implements Insertable<HeldTranscript> {
  final String recordingId;

  /// JSON: the transcript row, its segments, the auto tags and the chat rows
  /// the reset pinned to it ([HeldTranscript]).
  final String held;
  final DateTime createdAt;
  const HeldTranscript({
    required this.recordingId,
    required this.held,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['recording_id'] = Variable<String>(recordingId);
    map['held'] = Variable<String>(held);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  HeldTranscriptsCompanion toCompanion(bool nullToAbsent) {
    return HeldTranscriptsCompanion(
      recordingId: Value(recordingId),
      held: Value(held),
      createdAt: Value(createdAt),
    );
  }

  factory HeldTranscript.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HeldTranscript(
      recordingId: serializer.fromJson<String>(json['recordingId']),
      held: serializer.fromJson<String>(json['held']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'recordingId': serializer.toJson<String>(recordingId),
      'held': serializer.toJson<String>(held),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  HeldTranscript copyWith({
    String? recordingId,
    String? held,
    DateTime? createdAt,
  }) => HeldTranscript(
    recordingId: recordingId ?? this.recordingId,
    held: held ?? this.held,
    createdAt: createdAt ?? this.createdAt,
  );
  HeldTranscript copyWithCompanion(HeldTranscriptsCompanion data) {
    return HeldTranscript(
      recordingId: data.recordingId.present
          ? data.recordingId.value
          : this.recordingId,
      held: data.held.present ? data.held.value : this.held,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HeldTranscript(')
          ..write('recordingId: $recordingId, ')
          ..write('held: $held, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(recordingId, held, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HeldTranscript &&
          other.recordingId == this.recordingId &&
          other.held == this.held &&
          other.createdAt == this.createdAt);
}

class HeldTranscriptsCompanion extends UpdateCompanion<HeldTranscript> {
  final Value<String> recordingId;
  final Value<String> held;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const HeldTranscriptsCompanion({
    this.recordingId = const Value.absent(),
    this.held = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  HeldTranscriptsCompanion.insert({
    required String recordingId,
    required String held,
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : recordingId = Value(recordingId),
       held = Value(held);
  static Insertable<HeldTranscript> custom({
    Expression<String>? recordingId,
    Expression<String>? held,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (recordingId != null) 'recording_id': recordingId,
      if (held != null) 'held': held,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  HeldTranscriptsCompanion copyWith({
    Value<String>? recordingId,
    Value<String>? held,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return HeldTranscriptsCompanion(
      recordingId: recordingId ?? this.recordingId,
      held: held ?? this.held,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (recordingId.present) {
      map['recording_id'] = Variable<String>(recordingId.value);
    }
    if (held.present) {
      map['held'] = Variable<String>(held.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('HeldTranscriptsCompanion(')
          ..write('recordingId: $recordingId, ')
          ..write('held: $held, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $RecordingsTable recordings = $RecordingsTable(this);
  late final $TranscriptsTable transcripts = $TranscriptsTable(this);
  late final $TranscriptSegmentsTable transcriptSegments =
      $TranscriptSegmentsTable(this);
  late final $ChatMessagesTable chatMessages = $ChatMessagesTable(this);
  late final $UsageLogsTable usageLogs = $UsageLogsTable(this);
  late final $RecordingTagsTable recordingTags = $RecordingTagsTable(this);
  late final $LibraryThreadsTable libraryThreads = $LibraryThreadsTable(this);
  late final $LibraryMessagesTable libraryMessages = $LibraryMessagesTable(
    this,
  );
  late final $VoiceProfilesTable voiceProfiles = $VoiceProfilesTable(this);
  late final $VoiceProfileClipsTable voiceProfileClips =
      $VoiceProfileClipsTable(this);
  late final $HeldTranscriptsTable heldTranscripts = $HeldTranscriptsTable(
    this,
  );
  late final Index idxTranscriptsRecordingId = Index(
    'idx_transcripts_recording_id',
    'CREATE INDEX idx_transcripts_recording_id ON transcripts (recording_id)',
  );
  late final Index idxSegmentsTranscriptId = Index(
    'idx_segments_transcript_id',
    'CREATE INDEX idx_segments_transcript_id ON transcript_segments (transcript_id)',
  );
  late final Index idxChatMessagesRecordingId = Index(
    'idx_chat_messages_recording_id',
    'CREATE INDEX idx_chat_messages_recording_id ON chat_messages (recording_id)',
  );
  late final Index idxUsageLogsRecordingId = Index(
    'idx_usage_logs_recording_id',
    'CREATE INDEX idx_usage_logs_recording_id ON usage_logs (recording_id)',
  );
  late final Index idxUsageLogsCreatedAt = Index(
    'idx_usage_logs_created_at',
    'CREATE INDEX idx_usage_logs_created_at ON usage_logs (created_at)',
  );
  late final Index idxRecordingTagsRecordingId = Index(
    'idx_recording_tags_recording_id',
    'CREATE INDEX idx_recording_tags_recording_id ON recording_tags (recording_id)',
  );
  late final Index idxLibraryMessagesThreadId = Index(
    'idx_library_messages_thread_id',
    'CREATE INDEX idx_library_messages_thread_id ON library_messages (thread_id)',
  );
  late final Index idxVoiceProfileClipsProfileId = Index(
    'idx_voice_profile_clips_profile_id',
    'CREATE INDEX idx_voice_profile_clips_profile_id ON voice_profile_clips (profile_id)',
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    recordings,
    transcripts,
    transcriptSegments,
    chatMessages,
    usageLogs,
    recordingTags,
    libraryThreads,
    libraryMessages,
    voiceProfiles,
    voiceProfileClips,
    heldTranscripts,
    idxTranscriptsRecordingId,
    idxSegmentsTranscriptId,
    idxChatMessagesRecordingId,
    idxUsageLogsRecordingId,
    idxUsageLogsCreatedAt,
    idxRecordingTagsRecordingId,
    idxLibraryMessagesThreadId,
    idxVoiceProfileClipsProfileId,
  ];
}

typedef $$RecordingsTableCreateCompanionBuilder =
    RecordingsCompanion Function({
      required String id,
      required String title,
      Value<String> folder,
      required String audioFilePath,
      Value<int> durationMs,
      Value<int> fileSize,
      Value<bool> isTranscribed,
      Value<DateTime> createdAt,
      Value<JobStatus> jobStatus,
      Value<double?> jobProgress,
      Value<String?> jobError,
      Value<DateTime?> jobErrorAt,
      Value<String?> voicePick,
      Value<int> rowid,
    });
typedef $$RecordingsTableUpdateCompanionBuilder =
    RecordingsCompanion Function({
      Value<String> id,
      Value<String> title,
      Value<String> folder,
      Value<String> audioFilePath,
      Value<int> durationMs,
      Value<int> fileSize,
      Value<bool> isTranscribed,
      Value<DateTime> createdAt,
      Value<JobStatus> jobStatus,
      Value<double?> jobProgress,
      Value<String?> jobError,
      Value<DateTime?> jobErrorAt,
      Value<String?> voicePick,
      Value<int> rowid,
    });

class $$RecordingsTableFilterComposer
    extends Composer<_$AppDatabase, $RecordingsTable> {
  $$RecordingsTableFilterComposer({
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

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get folder => $composableBuilder(
    column: $table.folder,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get audioFilePath => $composableBuilder(
    column: $table.audioFilePath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get fileSize => $composableBuilder(
    column: $table.fileSize,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isTranscribed => $composableBuilder(
    column: $table.isTranscribed,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnWithTypeConverterFilters<JobStatus, JobStatus, String> get jobStatus =>
      $composableBuilder(
        column: $table.jobStatus,
        builder: (column) => ColumnWithTypeConverterFilters(column),
      );

  ColumnFilters<double> get jobProgress => $composableBuilder(
    column: $table.jobProgress,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get jobError => $composableBuilder(
    column: $table.jobError,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get jobErrorAt => $composableBuilder(
    column: $table.jobErrorAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get voicePick => $composableBuilder(
    column: $table.voicePick,
    builder: (column) => ColumnFilters(column),
  );
}

class $$RecordingsTableOrderingComposer
    extends Composer<_$AppDatabase, $RecordingsTable> {
  $$RecordingsTableOrderingComposer({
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

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get folder => $composableBuilder(
    column: $table.folder,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get audioFilePath => $composableBuilder(
    column: $table.audioFilePath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get fileSize => $composableBuilder(
    column: $table.fileSize,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isTranscribed => $composableBuilder(
    column: $table.isTranscribed,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get jobStatus => $composableBuilder(
    column: $table.jobStatus,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get jobProgress => $composableBuilder(
    column: $table.jobProgress,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get jobError => $composableBuilder(
    column: $table.jobError,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get jobErrorAt => $composableBuilder(
    column: $table.jobErrorAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get voicePick => $composableBuilder(
    column: $table.voicePick,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$RecordingsTableAnnotationComposer
    extends Composer<_$AppDatabase, $RecordingsTable> {
  $$RecordingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get folder =>
      $composableBuilder(column: $table.folder, builder: (column) => column);

  GeneratedColumn<String> get audioFilePath => $composableBuilder(
    column: $table.audioFilePath,
    builder: (column) => column,
  );

  GeneratedColumn<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => column,
  );

  GeneratedColumn<int> get fileSize =>
      $composableBuilder(column: $table.fileSize, builder: (column) => column);

  GeneratedColumn<bool> get isTranscribed => $composableBuilder(
    column: $table.isTranscribed,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumnWithTypeConverter<JobStatus, String> get jobStatus =>
      $composableBuilder(column: $table.jobStatus, builder: (column) => column);

  GeneratedColumn<double> get jobProgress => $composableBuilder(
    column: $table.jobProgress,
    builder: (column) => column,
  );

  GeneratedColumn<String> get jobError =>
      $composableBuilder(column: $table.jobError, builder: (column) => column);

  GeneratedColumn<DateTime> get jobErrorAt => $composableBuilder(
    column: $table.jobErrorAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get voicePick =>
      $composableBuilder(column: $table.voicePick, builder: (column) => column);
}

class $$RecordingsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $RecordingsTable,
          Recording,
          $$RecordingsTableFilterComposer,
          $$RecordingsTableOrderingComposer,
          $$RecordingsTableAnnotationComposer,
          $$RecordingsTableCreateCompanionBuilder,
          $$RecordingsTableUpdateCompanionBuilder,
          (
            Recording,
            BaseReferences<_$AppDatabase, $RecordingsTable, Recording>,
          ),
          Recording,
          PrefetchHooks Function()
        > {
  $$RecordingsTableTableManager(_$AppDatabase db, $RecordingsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$RecordingsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$RecordingsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$RecordingsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> folder = const Value.absent(),
                Value<String> audioFilePath = const Value.absent(),
                Value<int> durationMs = const Value.absent(),
                Value<int> fileSize = const Value.absent(),
                Value<bool> isTranscribed = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<JobStatus> jobStatus = const Value.absent(),
                Value<double?> jobProgress = const Value.absent(),
                Value<String?> jobError = const Value.absent(),
                Value<DateTime?> jobErrorAt = const Value.absent(),
                Value<String?> voicePick = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RecordingsCompanion(
                id: id,
                title: title,
                folder: folder,
                audioFilePath: audioFilePath,
                durationMs: durationMs,
                fileSize: fileSize,
                isTranscribed: isTranscribed,
                createdAt: createdAt,
                jobStatus: jobStatus,
                jobProgress: jobProgress,
                jobError: jobError,
                jobErrorAt: jobErrorAt,
                voicePick: voicePick,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String title,
                Value<String> folder = const Value.absent(),
                required String audioFilePath,
                Value<int> durationMs = const Value.absent(),
                Value<int> fileSize = const Value.absent(),
                Value<bool> isTranscribed = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<JobStatus> jobStatus = const Value.absent(),
                Value<double?> jobProgress = const Value.absent(),
                Value<String?> jobError = const Value.absent(),
                Value<DateTime?> jobErrorAt = const Value.absent(),
                Value<String?> voicePick = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RecordingsCompanion.insert(
                id: id,
                title: title,
                folder: folder,
                audioFilePath: audioFilePath,
                durationMs: durationMs,
                fileSize: fileSize,
                isTranscribed: isTranscribed,
                createdAt: createdAt,
                jobStatus: jobStatus,
                jobProgress: jobProgress,
                jobError: jobError,
                jobErrorAt: jobErrorAt,
                voicePick: voicePick,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$RecordingsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $RecordingsTable,
      Recording,
      $$RecordingsTableFilterComposer,
      $$RecordingsTableOrderingComposer,
      $$RecordingsTableAnnotationComposer,
      $$RecordingsTableCreateCompanionBuilder,
      $$RecordingsTableUpdateCompanionBuilder,
      (Recording, BaseReferences<_$AppDatabase, $RecordingsTable, Recording>),
      Recording,
      PrefetchHooks Function()
    >;
typedef $$TranscriptsTableCreateCompanionBuilder =
    TranscriptsCompanion Function({
      required String id,
      required String recordingId,
      required String fullText,
      Value<String?> summary,
      Value<String?> summaryModel,
      Value<DateTime> createdAt,
      Value<String?> summaryJson,
      Value<DateTime?> summaryAt,
      Value<String?> summaryPreset,
      Value<String?> summaryPrompt,
      Value<SummaryStatus> summaryStatus,
      Value<String?> summaryError,
      Value<DateTime?> summaryErrorAt,
      Value<String?> summaryErrorModel,
      Value<String?> speakerLinks,
      Value<String?> gist,
      Value<String?> voiceMatches,
      Value<String?> summaryTranscriptId,
      Value<int> rowid,
    });
typedef $$TranscriptsTableUpdateCompanionBuilder =
    TranscriptsCompanion Function({
      Value<String> id,
      Value<String> recordingId,
      Value<String> fullText,
      Value<String?> summary,
      Value<String?> summaryModel,
      Value<DateTime> createdAt,
      Value<String?> summaryJson,
      Value<DateTime?> summaryAt,
      Value<String?> summaryPreset,
      Value<String?> summaryPrompt,
      Value<SummaryStatus> summaryStatus,
      Value<String?> summaryError,
      Value<DateTime?> summaryErrorAt,
      Value<String?> summaryErrorModel,
      Value<String?> speakerLinks,
      Value<String?> gist,
      Value<String?> voiceMatches,
      Value<String?> summaryTranscriptId,
      Value<int> rowid,
    });

class $$TranscriptsTableFilterComposer
    extends Composer<_$AppDatabase, $TranscriptsTable> {
  $$TranscriptsTableFilterComposer({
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

  ColumnFilters<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get fullText => $composableBuilder(
    column: $table.fullText,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get summary => $composableBuilder(
    column: $table.summary,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get summaryModel => $composableBuilder(
    column: $table.summaryModel,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get summaryJson => $composableBuilder(
    column: $table.summaryJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get summaryAt => $composableBuilder(
    column: $table.summaryAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get summaryPreset => $composableBuilder(
    column: $table.summaryPreset,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get summaryPrompt => $composableBuilder(
    column: $table.summaryPrompt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnWithTypeConverterFilters<SummaryStatus, SummaryStatus, String>
  get summaryStatus => $composableBuilder(
    column: $table.summaryStatus,
    builder: (column) => ColumnWithTypeConverterFilters(column),
  );

  ColumnFilters<String> get summaryError => $composableBuilder(
    column: $table.summaryError,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get summaryErrorAt => $composableBuilder(
    column: $table.summaryErrorAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get summaryErrorModel => $composableBuilder(
    column: $table.summaryErrorModel,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get speakerLinks => $composableBuilder(
    column: $table.speakerLinks,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get gist => $composableBuilder(
    column: $table.gist,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get voiceMatches => $composableBuilder(
    column: $table.voiceMatches,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get summaryTranscriptId => $composableBuilder(
    column: $table.summaryTranscriptId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$TranscriptsTableOrderingComposer
    extends Composer<_$AppDatabase, $TranscriptsTable> {
  $$TranscriptsTableOrderingComposer({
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

  ColumnOrderings<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get fullText => $composableBuilder(
    column: $table.fullText,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get summary => $composableBuilder(
    column: $table.summary,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get summaryModel => $composableBuilder(
    column: $table.summaryModel,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get summaryJson => $composableBuilder(
    column: $table.summaryJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get summaryAt => $composableBuilder(
    column: $table.summaryAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get summaryPreset => $composableBuilder(
    column: $table.summaryPreset,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get summaryPrompt => $composableBuilder(
    column: $table.summaryPrompt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get summaryStatus => $composableBuilder(
    column: $table.summaryStatus,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get summaryError => $composableBuilder(
    column: $table.summaryError,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get summaryErrorAt => $composableBuilder(
    column: $table.summaryErrorAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get summaryErrorModel => $composableBuilder(
    column: $table.summaryErrorModel,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get speakerLinks => $composableBuilder(
    column: $table.speakerLinks,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get gist => $composableBuilder(
    column: $table.gist,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get voiceMatches => $composableBuilder(
    column: $table.voiceMatches,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get summaryTranscriptId => $composableBuilder(
    column: $table.summaryTranscriptId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$TranscriptsTableAnnotationComposer
    extends Composer<_$AppDatabase, $TranscriptsTable> {
  $$TranscriptsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get fullText =>
      $composableBuilder(column: $table.fullText, builder: (column) => column);

  GeneratedColumn<String> get summary =>
      $composableBuilder(column: $table.summary, builder: (column) => column);

  GeneratedColumn<String> get summaryModel => $composableBuilder(
    column: $table.summaryModel,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<String> get summaryJson => $composableBuilder(
    column: $table.summaryJson,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get summaryAt =>
      $composableBuilder(column: $table.summaryAt, builder: (column) => column);

  GeneratedColumn<String> get summaryPreset => $composableBuilder(
    column: $table.summaryPreset,
    builder: (column) => column,
  );

  GeneratedColumn<String> get summaryPrompt => $composableBuilder(
    column: $table.summaryPrompt,
    builder: (column) => column,
  );

  GeneratedColumnWithTypeConverter<SummaryStatus, String> get summaryStatus =>
      $composableBuilder(
        column: $table.summaryStatus,
        builder: (column) => column,
      );

  GeneratedColumn<String> get summaryError => $composableBuilder(
    column: $table.summaryError,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get summaryErrorAt => $composableBuilder(
    column: $table.summaryErrorAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get summaryErrorModel => $composableBuilder(
    column: $table.summaryErrorModel,
    builder: (column) => column,
  );

  GeneratedColumn<String> get speakerLinks => $composableBuilder(
    column: $table.speakerLinks,
    builder: (column) => column,
  );

  GeneratedColumn<String> get gist =>
      $composableBuilder(column: $table.gist, builder: (column) => column);

  GeneratedColumn<String> get voiceMatches => $composableBuilder(
    column: $table.voiceMatches,
    builder: (column) => column,
  );

  GeneratedColumn<String> get summaryTranscriptId => $composableBuilder(
    column: $table.summaryTranscriptId,
    builder: (column) => column,
  );
}

class $$TranscriptsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $TranscriptsTable,
          Transcript,
          $$TranscriptsTableFilterComposer,
          $$TranscriptsTableOrderingComposer,
          $$TranscriptsTableAnnotationComposer,
          $$TranscriptsTableCreateCompanionBuilder,
          $$TranscriptsTableUpdateCompanionBuilder,
          (
            Transcript,
            BaseReferences<_$AppDatabase, $TranscriptsTable, Transcript>,
          ),
          Transcript,
          PrefetchHooks Function()
        > {
  $$TranscriptsTableTableManager(_$AppDatabase db, $TranscriptsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$TranscriptsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$TranscriptsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$TranscriptsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> recordingId = const Value.absent(),
                Value<String> fullText = const Value.absent(),
                Value<String?> summary = const Value.absent(),
                Value<String?> summaryModel = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<String?> summaryJson = const Value.absent(),
                Value<DateTime?> summaryAt = const Value.absent(),
                Value<String?> summaryPreset = const Value.absent(),
                Value<String?> summaryPrompt = const Value.absent(),
                Value<SummaryStatus> summaryStatus = const Value.absent(),
                Value<String?> summaryError = const Value.absent(),
                Value<DateTime?> summaryErrorAt = const Value.absent(),
                Value<String?> summaryErrorModel = const Value.absent(),
                Value<String?> speakerLinks = const Value.absent(),
                Value<String?> gist = const Value.absent(),
                Value<String?> voiceMatches = const Value.absent(),
                Value<String?> summaryTranscriptId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TranscriptsCompanion(
                id: id,
                recordingId: recordingId,
                fullText: fullText,
                summary: summary,
                summaryModel: summaryModel,
                createdAt: createdAt,
                summaryJson: summaryJson,
                summaryAt: summaryAt,
                summaryPreset: summaryPreset,
                summaryPrompt: summaryPrompt,
                summaryStatus: summaryStatus,
                summaryError: summaryError,
                summaryErrorAt: summaryErrorAt,
                summaryErrorModel: summaryErrorModel,
                speakerLinks: speakerLinks,
                gist: gist,
                voiceMatches: voiceMatches,
                summaryTranscriptId: summaryTranscriptId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String recordingId,
                required String fullText,
                Value<String?> summary = const Value.absent(),
                Value<String?> summaryModel = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<String?> summaryJson = const Value.absent(),
                Value<DateTime?> summaryAt = const Value.absent(),
                Value<String?> summaryPreset = const Value.absent(),
                Value<String?> summaryPrompt = const Value.absent(),
                Value<SummaryStatus> summaryStatus = const Value.absent(),
                Value<String?> summaryError = const Value.absent(),
                Value<DateTime?> summaryErrorAt = const Value.absent(),
                Value<String?> summaryErrorModel = const Value.absent(),
                Value<String?> speakerLinks = const Value.absent(),
                Value<String?> gist = const Value.absent(),
                Value<String?> voiceMatches = const Value.absent(),
                Value<String?> summaryTranscriptId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TranscriptsCompanion.insert(
                id: id,
                recordingId: recordingId,
                fullText: fullText,
                summary: summary,
                summaryModel: summaryModel,
                createdAt: createdAt,
                summaryJson: summaryJson,
                summaryAt: summaryAt,
                summaryPreset: summaryPreset,
                summaryPrompt: summaryPrompt,
                summaryStatus: summaryStatus,
                summaryError: summaryError,
                summaryErrorAt: summaryErrorAt,
                summaryErrorModel: summaryErrorModel,
                speakerLinks: speakerLinks,
                gist: gist,
                voiceMatches: voiceMatches,
                summaryTranscriptId: summaryTranscriptId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$TranscriptsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $TranscriptsTable,
      Transcript,
      $$TranscriptsTableFilterComposer,
      $$TranscriptsTableOrderingComposer,
      $$TranscriptsTableAnnotationComposer,
      $$TranscriptsTableCreateCompanionBuilder,
      $$TranscriptsTableUpdateCompanionBuilder,
      (
        Transcript,
        BaseReferences<_$AppDatabase, $TranscriptsTable, Transcript>,
      ),
      Transcript,
      PrefetchHooks Function()
    >;
typedef $$TranscriptSegmentsTableCreateCompanionBuilder =
    TranscriptSegmentsCompanion Function({
      Value<int> id,
      required String transcriptId,
      required String speakerId,
      required String speakerLabel,
      required int startMs,
      required int endMs,
      required String segmentText,
      required int orderIndex,
    });
typedef $$TranscriptSegmentsTableUpdateCompanionBuilder =
    TranscriptSegmentsCompanion Function({
      Value<int> id,
      Value<String> transcriptId,
      Value<String> speakerId,
      Value<String> speakerLabel,
      Value<int> startMs,
      Value<int> endMs,
      Value<String> segmentText,
      Value<int> orderIndex,
    });

class $$TranscriptSegmentsTableFilterComposer
    extends Composer<_$AppDatabase, $TranscriptSegmentsTable> {
  $$TranscriptSegmentsTableFilterComposer({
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

  ColumnFilters<String> get transcriptId => $composableBuilder(
    column: $table.transcriptId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get speakerId => $composableBuilder(
    column: $table.speakerId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get speakerLabel => $composableBuilder(
    column: $table.speakerLabel,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get startMs => $composableBuilder(
    column: $table.startMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get endMs => $composableBuilder(
    column: $table.endMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get segmentText => $composableBuilder(
    column: $table.segmentText,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get orderIndex => $composableBuilder(
    column: $table.orderIndex,
    builder: (column) => ColumnFilters(column),
  );
}

class $$TranscriptSegmentsTableOrderingComposer
    extends Composer<_$AppDatabase, $TranscriptSegmentsTable> {
  $$TranscriptSegmentsTableOrderingComposer({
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

  ColumnOrderings<String> get transcriptId => $composableBuilder(
    column: $table.transcriptId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get speakerId => $composableBuilder(
    column: $table.speakerId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get speakerLabel => $composableBuilder(
    column: $table.speakerLabel,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get startMs => $composableBuilder(
    column: $table.startMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get endMs => $composableBuilder(
    column: $table.endMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get segmentText => $composableBuilder(
    column: $table.segmentText,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get orderIndex => $composableBuilder(
    column: $table.orderIndex,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$TranscriptSegmentsTableAnnotationComposer
    extends Composer<_$AppDatabase, $TranscriptSegmentsTable> {
  $$TranscriptSegmentsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get transcriptId => $composableBuilder(
    column: $table.transcriptId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get speakerId =>
      $composableBuilder(column: $table.speakerId, builder: (column) => column);

  GeneratedColumn<String> get speakerLabel => $composableBuilder(
    column: $table.speakerLabel,
    builder: (column) => column,
  );

  GeneratedColumn<int> get startMs =>
      $composableBuilder(column: $table.startMs, builder: (column) => column);

  GeneratedColumn<int> get endMs =>
      $composableBuilder(column: $table.endMs, builder: (column) => column);

  GeneratedColumn<String> get segmentText => $composableBuilder(
    column: $table.segmentText,
    builder: (column) => column,
  );

  GeneratedColumn<int> get orderIndex => $composableBuilder(
    column: $table.orderIndex,
    builder: (column) => column,
  );
}

class $$TranscriptSegmentsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $TranscriptSegmentsTable,
          TranscriptSegment,
          $$TranscriptSegmentsTableFilterComposer,
          $$TranscriptSegmentsTableOrderingComposer,
          $$TranscriptSegmentsTableAnnotationComposer,
          $$TranscriptSegmentsTableCreateCompanionBuilder,
          $$TranscriptSegmentsTableUpdateCompanionBuilder,
          (
            TranscriptSegment,
            BaseReferences<
              _$AppDatabase,
              $TranscriptSegmentsTable,
              TranscriptSegment
            >,
          ),
          TranscriptSegment,
          PrefetchHooks Function()
        > {
  $$TranscriptSegmentsTableTableManager(
    _$AppDatabase db,
    $TranscriptSegmentsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$TranscriptSegmentsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$TranscriptSegmentsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$TranscriptSegmentsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> transcriptId = const Value.absent(),
                Value<String> speakerId = const Value.absent(),
                Value<String> speakerLabel = const Value.absent(),
                Value<int> startMs = const Value.absent(),
                Value<int> endMs = const Value.absent(),
                Value<String> segmentText = const Value.absent(),
                Value<int> orderIndex = const Value.absent(),
              }) => TranscriptSegmentsCompanion(
                id: id,
                transcriptId: transcriptId,
                speakerId: speakerId,
                speakerLabel: speakerLabel,
                startMs: startMs,
                endMs: endMs,
                segmentText: segmentText,
                orderIndex: orderIndex,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String transcriptId,
                required String speakerId,
                required String speakerLabel,
                required int startMs,
                required int endMs,
                required String segmentText,
                required int orderIndex,
              }) => TranscriptSegmentsCompanion.insert(
                id: id,
                transcriptId: transcriptId,
                speakerId: speakerId,
                speakerLabel: speakerLabel,
                startMs: startMs,
                endMs: endMs,
                segmentText: segmentText,
                orderIndex: orderIndex,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$TranscriptSegmentsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $TranscriptSegmentsTable,
      TranscriptSegment,
      $$TranscriptSegmentsTableFilterComposer,
      $$TranscriptSegmentsTableOrderingComposer,
      $$TranscriptSegmentsTableAnnotationComposer,
      $$TranscriptSegmentsTableCreateCompanionBuilder,
      $$TranscriptSegmentsTableUpdateCompanionBuilder,
      (
        TranscriptSegment,
        BaseReferences<
          _$AppDatabase,
          $TranscriptSegmentsTable,
          TranscriptSegment
        >,
      ),
      TranscriptSegment,
      PrefetchHooks Function()
    >;
typedef $$ChatMessagesTableCreateCompanionBuilder =
    ChatMessagesCompanion Function({
      required String id,
      required String recordingId,
      required String role,
      required String content,
      required String model,
      Value<DateTime> createdAt,
      Value<double?> costUsd,
      Value<String?> sources,
      Value<bool> stopped,
      Value<String?> transcriptId,
      Value<int> rowid,
    });
typedef $$ChatMessagesTableUpdateCompanionBuilder =
    ChatMessagesCompanion Function({
      Value<String> id,
      Value<String> recordingId,
      Value<String> role,
      Value<String> content,
      Value<String> model,
      Value<DateTime> createdAt,
      Value<double?> costUsd,
      Value<String?> sources,
      Value<bool> stopped,
      Value<String?> transcriptId,
      Value<int> rowid,
    });

class $$ChatMessagesTableFilterComposer
    extends Composer<_$AppDatabase, $ChatMessagesTable> {
  $$ChatMessagesTableFilterComposer({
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

  ColumnFilters<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get role => $composableBuilder(
    column: $table.role,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get content => $composableBuilder(
    column: $table.content,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get model => $composableBuilder(
    column: $table.model,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get costUsd => $composableBuilder(
    column: $table.costUsd,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sources => $composableBuilder(
    column: $table.sources,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get stopped => $composableBuilder(
    column: $table.stopped,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get transcriptId => $composableBuilder(
    column: $table.transcriptId,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ChatMessagesTableOrderingComposer
    extends Composer<_$AppDatabase, $ChatMessagesTable> {
  $$ChatMessagesTableOrderingComposer({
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

  ColumnOrderings<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get role => $composableBuilder(
    column: $table.role,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get content => $composableBuilder(
    column: $table.content,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get model => $composableBuilder(
    column: $table.model,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get costUsd => $composableBuilder(
    column: $table.costUsd,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sources => $composableBuilder(
    column: $table.sources,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get stopped => $composableBuilder(
    column: $table.stopped,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get transcriptId => $composableBuilder(
    column: $table.transcriptId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ChatMessagesTableAnnotationComposer
    extends Composer<_$AppDatabase, $ChatMessagesTable> {
  $$ChatMessagesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get role =>
      $composableBuilder(column: $table.role, builder: (column) => column);

  GeneratedColumn<String> get content =>
      $composableBuilder(column: $table.content, builder: (column) => column);

  GeneratedColumn<String> get model =>
      $composableBuilder(column: $table.model, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<double> get costUsd =>
      $composableBuilder(column: $table.costUsd, builder: (column) => column);

  GeneratedColumn<String> get sources =>
      $composableBuilder(column: $table.sources, builder: (column) => column);

  GeneratedColumn<bool> get stopped =>
      $composableBuilder(column: $table.stopped, builder: (column) => column);

  GeneratedColumn<String> get transcriptId => $composableBuilder(
    column: $table.transcriptId,
    builder: (column) => column,
  );
}

class $$ChatMessagesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ChatMessagesTable,
          ChatMessage,
          $$ChatMessagesTableFilterComposer,
          $$ChatMessagesTableOrderingComposer,
          $$ChatMessagesTableAnnotationComposer,
          $$ChatMessagesTableCreateCompanionBuilder,
          $$ChatMessagesTableUpdateCompanionBuilder,
          (
            ChatMessage,
            BaseReferences<_$AppDatabase, $ChatMessagesTable, ChatMessage>,
          ),
          ChatMessage,
          PrefetchHooks Function()
        > {
  $$ChatMessagesTableTableManager(_$AppDatabase db, $ChatMessagesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ChatMessagesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ChatMessagesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ChatMessagesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> recordingId = const Value.absent(),
                Value<String> role = const Value.absent(),
                Value<String> content = const Value.absent(),
                Value<String> model = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<double?> costUsd = const Value.absent(),
                Value<String?> sources = const Value.absent(),
                Value<bool> stopped = const Value.absent(),
                Value<String?> transcriptId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ChatMessagesCompanion(
                id: id,
                recordingId: recordingId,
                role: role,
                content: content,
                model: model,
                createdAt: createdAt,
                costUsd: costUsd,
                sources: sources,
                stopped: stopped,
                transcriptId: transcriptId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String recordingId,
                required String role,
                required String content,
                required String model,
                Value<DateTime> createdAt = const Value.absent(),
                Value<double?> costUsd = const Value.absent(),
                Value<String?> sources = const Value.absent(),
                Value<bool> stopped = const Value.absent(),
                Value<String?> transcriptId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ChatMessagesCompanion.insert(
                id: id,
                recordingId: recordingId,
                role: role,
                content: content,
                model: model,
                createdAt: createdAt,
                costUsd: costUsd,
                sources: sources,
                stopped: stopped,
                transcriptId: transcriptId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ChatMessagesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ChatMessagesTable,
      ChatMessage,
      $$ChatMessagesTableFilterComposer,
      $$ChatMessagesTableOrderingComposer,
      $$ChatMessagesTableAnnotationComposer,
      $$ChatMessagesTableCreateCompanionBuilder,
      $$ChatMessagesTableUpdateCompanionBuilder,
      (
        ChatMessage,
        BaseReferences<_$AppDatabase, $ChatMessagesTable, ChatMessage>,
      ),
      ChatMessage,
      PrefetchHooks Function()
    >;
typedef $$UsageLogsTableCreateCompanionBuilder =
    UsageLogsCompanion Function({
      Value<int> id,
      required String operationType,
      required String model,
      required String provider,
      Value<int> inputTokens,
      Value<int> outputTokens,
      Value<int> audioDurationSeconds,
      required double costUsd,
      Value<String?> recordingId,
      Value<DateTime> createdAt,
    });
typedef $$UsageLogsTableUpdateCompanionBuilder =
    UsageLogsCompanion Function({
      Value<int> id,
      Value<String> operationType,
      Value<String> model,
      Value<String> provider,
      Value<int> inputTokens,
      Value<int> outputTokens,
      Value<int> audioDurationSeconds,
      Value<double> costUsd,
      Value<String?> recordingId,
      Value<DateTime> createdAt,
    });

class $$UsageLogsTableFilterComposer
    extends Composer<_$AppDatabase, $UsageLogsTable> {
  $$UsageLogsTableFilterComposer({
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

  ColumnFilters<String> get operationType => $composableBuilder(
    column: $table.operationType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get model => $composableBuilder(
    column: $table.model,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get provider => $composableBuilder(
    column: $table.provider,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get inputTokens => $composableBuilder(
    column: $table.inputTokens,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get outputTokens => $composableBuilder(
    column: $table.outputTokens,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get audioDurationSeconds => $composableBuilder(
    column: $table.audioDurationSeconds,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get costUsd => $composableBuilder(
    column: $table.costUsd,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$UsageLogsTableOrderingComposer
    extends Composer<_$AppDatabase, $UsageLogsTable> {
  $$UsageLogsTableOrderingComposer({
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

  ColumnOrderings<String> get operationType => $composableBuilder(
    column: $table.operationType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get model => $composableBuilder(
    column: $table.model,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get provider => $composableBuilder(
    column: $table.provider,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get inputTokens => $composableBuilder(
    column: $table.inputTokens,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get outputTokens => $composableBuilder(
    column: $table.outputTokens,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get audioDurationSeconds => $composableBuilder(
    column: $table.audioDurationSeconds,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get costUsd => $composableBuilder(
    column: $table.costUsd,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$UsageLogsTableAnnotationComposer
    extends Composer<_$AppDatabase, $UsageLogsTable> {
  $$UsageLogsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get operationType => $composableBuilder(
    column: $table.operationType,
    builder: (column) => column,
  );

  GeneratedColumn<String> get model =>
      $composableBuilder(column: $table.model, builder: (column) => column);

  GeneratedColumn<String> get provider =>
      $composableBuilder(column: $table.provider, builder: (column) => column);

  GeneratedColumn<int> get inputTokens => $composableBuilder(
    column: $table.inputTokens,
    builder: (column) => column,
  );

  GeneratedColumn<int> get outputTokens => $composableBuilder(
    column: $table.outputTokens,
    builder: (column) => column,
  );

  GeneratedColumn<int> get audioDurationSeconds => $composableBuilder(
    column: $table.audioDurationSeconds,
    builder: (column) => column,
  );

  GeneratedColumn<double> get costUsd =>
      $composableBuilder(column: $table.costUsd, builder: (column) => column);

  GeneratedColumn<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$UsageLogsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $UsageLogsTable,
          UsageLog,
          $$UsageLogsTableFilterComposer,
          $$UsageLogsTableOrderingComposer,
          $$UsageLogsTableAnnotationComposer,
          $$UsageLogsTableCreateCompanionBuilder,
          $$UsageLogsTableUpdateCompanionBuilder,
          (UsageLog, BaseReferences<_$AppDatabase, $UsageLogsTable, UsageLog>),
          UsageLog,
          PrefetchHooks Function()
        > {
  $$UsageLogsTableTableManager(_$AppDatabase db, $UsageLogsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$UsageLogsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$UsageLogsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$UsageLogsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> operationType = const Value.absent(),
                Value<String> model = const Value.absent(),
                Value<String> provider = const Value.absent(),
                Value<int> inputTokens = const Value.absent(),
                Value<int> outputTokens = const Value.absent(),
                Value<int> audioDurationSeconds = const Value.absent(),
                Value<double> costUsd = const Value.absent(),
                Value<String?> recordingId = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
              }) => UsageLogsCompanion(
                id: id,
                operationType: operationType,
                model: model,
                provider: provider,
                inputTokens: inputTokens,
                outputTokens: outputTokens,
                audioDurationSeconds: audioDurationSeconds,
                costUsd: costUsd,
                recordingId: recordingId,
                createdAt: createdAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String operationType,
                required String model,
                required String provider,
                Value<int> inputTokens = const Value.absent(),
                Value<int> outputTokens = const Value.absent(),
                Value<int> audioDurationSeconds = const Value.absent(),
                required double costUsd,
                Value<String?> recordingId = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
              }) => UsageLogsCompanion.insert(
                id: id,
                operationType: operationType,
                model: model,
                provider: provider,
                inputTokens: inputTokens,
                outputTokens: outputTokens,
                audioDurationSeconds: audioDurationSeconds,
                costUsd: costUsd,
                recordingId: recordingId,
                createdAt: createdAt,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$UsageLogsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $UsageLogsTable,
      UsageLog,
      $$UsageLogsTableFilterComposer,
      $$UsageLogsTableOrderingComposer,
      $$UsageLogsTableAnnotationComposer,
      $$UsageLogsTableCreateCompanionBuilder,
      $$UsageLogsTableUpdateCompanionBuilder,
      (UsageLog, BaseReferences<_$AppDatabase, $UsageLogsTable, UsageLog>),
      UsageLog,
      PrefetchHooks Function()
    >;
typedef $$RecordingTagsTableCreateCompanionBuilder =
    RecordingTagsCompanion Function({
      Value<int> id,
      required String recordingId,
      required String tag,
      Value<bool> isAutoGenerated,
      Value<DateTime> createdAt,
    });
typedef $$RecordingTagsTableUpdateCompanionBuilder =
    RecordingTagsCompanion Function({
      Value<int> id,
      Value<String> recordingId,
      Value<String> tag,
      Value<bool> isAutoGenerated,
      Value<DateTime> createdAt,
    });

class $$RecordingTagsTableFilterComposer
    extends Composer<_$AppDatabase, $RecordingTagsTable> {
  $$RecordingTagsTableFilterComposer({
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

  ColumnFilters<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get tag => $composableBuilder(
    column: $table.tag,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isAutoGenerated => $composableBuilder(
    column: $table.isAutoGenerated,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$RecordingTagsTableOrderingComposer
    extends Composer<_$AppDatabase, $RecordingTagsTable> {
  $$RecordingTagsTableOrderingComposer({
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

  ColumnOrderings<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get tag => $composableBuilder(
    column: $table.tag,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isAutoGenerated => $composableBuilder(
    column: $table.isAutoGenerated,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$RecordingTagsTableAnnotationComposer
    extends Composer<_$AppDatabase, $RecordingTagsTable> {
  $$RecordingTagsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get tag =>
      $composableBuilder(column: $table.tag, builder: (column) => column);

  GeneratedColumn<bool> get isAutoGenerated => $composableBuilder(
    column: $table.isAutoGenerated,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$RecordingTagsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $RecordingTagsTable,
          RecordingTag,
          $$RecordingTagsTableFilterComposer,
          $$RecordingTagsTableOrderingComposer,
          $$RecordingTagsTableAnnotationComposer,
          $$RecordingTagsTableCreateCompanionBuilder,
          $$RecordingTagsTableUpdateCompanionBuilder,
          (
            RecordingTag,
            BaseReferences<_$AppDatabase, $RecordingTagsTable, RecordingTag>,
          ),
          RecordingTag,
          PrefetchHooks Function()
        > {
  $$RecordingTagsTableTableManager(_$AppDatabase db, $RecordingTagsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$RecordingTagsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$RecordingTagsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$RecordingTagsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> recordingId = const Value.absent(),
                Value<String> tag = const Value.absent(),
                Value<bool> isAutoGenerated = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
              }) => RecordingTagsCompanion(
                id: id,
                recordingId: recordingId,
                tag: tag,
                isAutoGenerated: isAutoGenerated,
                createdAt: createdAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String recordingId,
                required String tag,
                Value<bool> isAutoGenerated = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
              }) => RecordingTagsCompanion.insert(
                id: id,
                recordingId: recordingId,
                tag: tag,
                isAutoGenerated: isAutoGenerated,
                createdAt: createdAt,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$RecordingTagsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $RecordingTagsTable,
      RecordingTag,
      $$RecordingTagsTableFilterComposer,
      $$RecordingTagsTableOrderingComposer,
      $$RecordingTagsTableAnnotationComposer,
      $$RecordingTagsTableCreateCompanionBuilder,
      $$RecordingTagsTableUpdateCompanionBuilder,
      (
        RecordingTag,
        BaseReferences<_$AppDatabase, $RecordingTagsTable, RecordingTag>,
      ),
      RecordingTag,
      PrefetchHooks Function()
    >;
typedef $$LibraryThreadsTableCreateCompanionBuilder =
    LibraryThreadsCompanion Function({
      required String id,
      required String scope,
      Value<String?> recordingIds,
      Value<int> scopeCount,
      Value<bool> picked,
      Value<int> droppedPicks,
      Value<String?> droppedForModel,
      Value<int?> droppedForCapTokens,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });
typedef $$LibraryThreadsTableUpdateCompanionBuilder =
    LibraryThreadsCompanion Function({
      Value<String> id,
      Value<String> scope,
      Value<String?> recordingIds,
      Value<int> scopeCount,
      Value<bool> picked,
      Value<int> droppedPicks,
      Value<String?> droppedForModel,
      Value<int?> droppedForCapTokens,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });

class $$LibraryThreadsTableFilterComposer
    extends Composer<_$AppDatabase, $LibraryThreadsTable> {
  $$LibraryThreadsTableFilterComposer({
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

  ColumnFilters<String> get scope => $composableBuilder(
    column: $table.scope,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get recordingIds => $composableBuilder(
    column: $table.recordingIds,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get scopeCount => $composableBuilder(
    column: $table.scopeCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get picked => $composableBuilder(
    column: $table.picked,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get droppedPicks => $composableBuilder(
    column: $table.droppedPicks,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get droppedForModel => $composableBuilder(
    column: $table.droppedForModel,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get droppedForCapTokens => $composableBuilder(
    column: $table.droppedForCapTokens,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$LibraryThreadsTableOrderingComposer
    extends Composer<_$AppDatabase, $LibraryThreadsTable> {
  $$LibraryThreadsTableOrderingComposer({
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

  ColumnOrderings<String> get scope => $composableBuilder(
    column: $table.scope,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get recordingIds => $composableBuilder(
    column: $table.recordingIds,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get scopeCount => $composableBuilder(
    column: $table.scopeCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get picked => $composableBuilder(
    column: $table.picked,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get droppedPicks => $composableBuilder(
    column: $table.droppedPicks,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get droppedForModel => $composableBuilder(
    column: $table.droppedForModel,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get droppedForCapTokens => $composableBuilder(
    column: $table.droppedForCapTokens,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$LibraryThreadsTableAnnotationComposer
    extends Composer<_$AppDatabase, $LibraryThreadsTable> {
  $$LibraryThreadsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get scope =>
      $composableBuilder(column: $table.scope, builder: (column) => column);

  GeneratedColumn<String> get recordingIds => $composableBuilder(
    column: $table.recordingIds,
    builder: (column) => column,
  );

  GeneratedColumn<int> get scopeCount => $composableBuilder(
    column: $table.scopeCount,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get picked =>
      $composableBuilder(column: $table.picked, builder: (column) => column);

  GeneratedColumn<int> get droppedPicks => $composableBuilder(
    column: $table.droppedPicks,
    builder: (column) => column,
  );

  GeneratedColumn<String> get droppedForModel => $composableBuilder(
    column: $table.droppedForModel,
    builder: (column) => column,
  );

  GeneratedColumn<int> get droppedForCapTokens => $composableBuilder(
    column: $table.droppedForCapTokens,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$LibraryThreadsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $LibraryThreadsTable,
          LibraryThread,
          $$LibraryThreadsTableFilterComposer,
          $$LibraryThreadsTableOrderingComposer,
          $$LibraryThreadsTableAnnotationComposer,
          $$LibraryThreadsTableCreateCompanionBuilder,
          $$LibraryThreadsTableUpdateCompanionBuilder,
          (
            LibraryThread,
            BaseReferences<_$AppDatabase, $LibraryThreadsTable, LibraryThread>,
          ),
          LibraryThread,
          PrefetchHooks Function()
        > {
  $$LibraryThreadsTableTableManager(
    _$AppDatabase db,
    $LibraryThreadsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LibraryThreadsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LibraryThreadsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LibraryThreadsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> scope = const Value.absent(),
                Value<String?> recordingIds = const Value.absent(),
                Value<int> scopeCount = const Value.absent(),
                Value<bool> picked = const Value.absent(),
                Value<int> droppedPicks = const Value.absent(),
                Value<String?> droppedForModel = const Value.absent(),
                Value<int?> droppedForCapTokens = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LibraryThreadsCompanion(
                id: id,
                scope: scope,
                recordingIds: recordingIds,
                scopeCount: scopeCount,
                picked: picked,
                droppedPicks: droppedPicks,
                droppedForModel: droppedForModel,
                droppedForCapTokens: droppedForCapTokens,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String scope,
                Value<String?> recordingIds = const Value.absent(),
                Value<int> scopeCount = const Value.absent(),
                Value<bool> picked = const Value.absent(),
                Value<int> droppedPicks = const Value.absent(),
                Value<String?> droppedForModel = const Value.absent(),
                Value<int?> droppedForCapTokens = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LibraryThreadsCompanion.insert(
                id: id,
                scope: scope,
                recordingIds: recordingIds,
                scopeCount: scopeCount,
                picked: picked,
                droppedPicks: droppedPicks,
                droppedForModel: droppedForModel,
                droppedForCapTokens: droppedForCapTokens,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LibraryThreadsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $LibraryThreadsTable,
      LibraryThread,
      $$LibraryThreadsTableFilterComposer,
      $$LibraryThreadsTableOrderingComposer,
      $$LibraryThreadsTableAnnotationComposer,
      $$LibraryThreadsTableCreateCompanionBuilder,
      $$LibraryThreadsTableUpdateCompanionBuilder,
      (
        LibraryThread,
        BaseReferences<_$AppDatabase, $LibraryThreadsTable, LibraryThread>,
      ),
      LibraryThread,
      PrefetchHooks Function()
    >;
typedef $$LibraryMessagesTableCreateCompanionBuilder =
    LibraryMessagesCompanion Function({
      required String id,
      required String threadId,
      required String role,
      required String content,
      required String model,
      Value<DateTime> createdAt,
      Value<double?> costUsd,
      Value<String?> sources,
      Value<bool> stopped,
      Value<int?> lookedIn,
      Value<int> rowid,
    });
typedef $$LibraryMessagesTableUpdateCompanionBuilder =
    LibraryMessagesCompanion Function({
      Value<String> id,
      Value<String> threadId,
      Value<String> role,
      Value<String> content,
      Value<String> model,
      Value<DateTime> createdAt,
      Value<double?> costUsd,
      Value<String?> sources,
      Value<bool> stopped,
      Value<int?> lookedIn,
      Value<int> rowid,
    });

class $$LibraryMessagesTableFilterComposer
    extends Composer<_$AppDatabase, $LibraryMessagesTable> {
  $$LibraryMessagesTableFilterComposer({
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

  ColumnFilters<String> get threadId => $composableBuilder(
    column: $table.threadId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get role => $composableBuilder(
    column: $table.role,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get content => $composableBuilder(
    column: $table.content,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get model => $composableBuilder(
    column: $table.model,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get costUsd => $composableBuilder(
    column: $table.costUsd,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sources => $composableBuilder(
    column: $table.sources,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get stopped => $composableBuilder(
    column: $table.stopped,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lookedIn => $composableBuilder(
    column: $table.lookedIn,
    builder: (column) => ColumnFilters(column),
  );
}

class $$LibraryMessagesTableOrderingComposer
    extends Composer<_$AppDatabase, $LibraryMessagesTable> {
  $$LibraryMessagesTableOrderingComposer({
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

  ColumnOrderings<String> get threadId => $composableBuilder(
    column: $table.threadId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get role => $composableBuilder(
    column: $table.role,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get content => $composableBuilder(
    column: $table.content,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get model => $composableBuilder(
    column: $table.model,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get costUsd => $composableBuilder(
    column: $table.costUsd,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sources => $composableBuilder(
    column: $table.sources,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get stopped => $composableBuilder(
    column: $table.stopped,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lookedIn => $composableBuilder(
    column: $table.lookedIn,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$LibraryMessagesTableAnnotationComposer
    extends Composer<_$AppDatabase, $LibraryMessagesTable> {
  $$LibraryMessagesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get threadId =>
      $composableBuilder(column: $table.threadId, builder: (column) => column);

  GeneratedColumn<String> get role =>
      $composableBuilder(column: $table.role, builder: (column) => column);

  GeneratedColumn<String> get content =>
      $composableBuilder(column: $table.content, builder: (column) => column);

  GeneratedColumn<String> get model =>
      $composableBuilder(column: $table.model, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<double> get costUsd =>
      $composableBuilder(column: $table.costUsd, builder: (column) => column);

  GeneratedColumn<String> get sources =>
      $composableBuilder(column: $table.sources, builder: (column) => column);

  GeneratedColumn<bool> get stopped =>
      $composableBuilder(column: $table.stopped, builder: (column) => column);

  GeneratedColumn<int> get lookedIn =>
      $composableBuilder(column: $table.lookedIn, builder: (column) => column);
}

class $$LibraryMessagesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $LibraryMessagesTable,
          LibraryMessage,
          $$LibraryMessagesTableFilterComposer,
          $$LibraryMessagesTableOrderingComposer,
          $$LibraryMessagesTableAnnotationComposer,
          $$LibraryMessagesTableCreateCompanionBuilder,
          $$LibraryMessagesTableUpdateCompanionBuilder,
          (
            LibraryMessage,
            BaseReferences<
              _$AppDatabase,
              $LibraryMessagesTable,
              LibraryMessage
            >,
          ),
          LibraryMessage,
          PrefetchHooks Function()
        > {
  $$LibraryMessagesTableTableManager(
    _$AppDatabase db,
    $LibraryMessagesTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LibraryMessagesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LibraryMessagesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LibraryMessagesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> threadId = const Value.absent(),
                Value<String> role = const Value.absent(),
                Value<String> content = const Value.absent(),
                Value<String> model = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<double?> costUsd = const Value.absent(),
                Value<String?> sources = const Value.absent(),
                Value<bool> stopped = const Value.absent(),
                Value<int?> lookedIn = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LibraryMessagesCompanion(
                id: id,
                threadId: threadId,
                role: role,
                content: content,
                model: model,
                createdAt: createdAt,
                costUsd: costUsd,
                sources: sources,
                stopped: stopped,
                lookedIn: lookedIn,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String threadId,
                required String role,
                required String content,
                required String model,
                Value<DateTime> createdAt = const Value.absent(),
                Value<double?> costUsd = const Value.absent(),
                Value<String?> sources = const Value.absent(),
                Value<bool> stopped = const Value.absent(),
                Value<int?> lookedIn = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LibraryMessagesCompanion.insert(
                id: id,
                threadId: threadId,
                role: role,
                content: content,
                model: model,
                createdAt: createdAt,
                costUsd: costUsd,
                sources: sources,
                stopped: stopped,
                lookedIn: lookedIn,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LibraryMessagesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $LibraryMessagesTable,
      LibraryMessage,
      $$LibraryMessagesTableFilterComposer,
      $$LibraryMessagesTableOrderingComposer,
      $$LibraryMessagesTableAnnotationComposer,
      $$LibraryMessagesTableCreateCompanionBuilder,
      $$LibraryMessagesTableUpdateCompanionBuilder,
      (
        LibraryMessage,
        BaseReferences<_$AppDatabase, $LibraryMessagesTable, LibraryMessage>,
      ),
      LibraryMessage,
      PrefetchHooks Function()
    >;
typedef $$VoiceProfilesTableCreateCompanionBuilder =
    VoiceProfilesCompanion Function({
      required String id,
      required String name,
      Value<int> colorIndex,
      Value<int> sortOrder,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });
typedef $$VoiceProfilesTableUpdateCompanionBuilder =
    VoiceProfilesCompanion Function({
      Value<String> id,
      Value<String> name,
      Value<int> colorIndex,
      Value<int> sortOrder,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });

class $$VoiceProfilesTableFilterComposer
    extends Composer<_$AppDatabase, $VoiceProfilesTable> {
  $$VoiceProfilesTableFilterComposer({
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

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get colorIndex => $composableBuilder(
    column: $table.colorIndex,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sortOrder => $composableBuilder(
    column: $table.sortOrder,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$VoiceProfilesTableOrderingComposer
    extends Composer<_$AppDatabase, $VoiceProfilesTable> {
  $$VoiceProfilesTableOrderingComposer({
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

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get colorIndex => $composableBuilder(
    column: $table.colorIndex,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sortOrder => $composableBuilder(
    column: $table.sortOrder,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$VoiceProfilesTableAnnotationComposer
    extends Composer<_$AppDatabase, $VoiceProfilesTable> {
  $$VoiceProfilesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<int> get colorIndex => $composableBuilder(
    column: $table.colorIndex,
    builder: (column) => column,
  );

  GeneratedColumn<int> get sortOrder =>
      $composableBuilder(column: $table.sortOrder, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$VoiceProfilesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $VoiceProfilesTable,
          VoiceProfile,
          $$VoiceProfilesTableFilterComposer,
          $$VoiceProfilesTableOrderingComposer,
          $$VoiceProfilesTableAnnotationComposer,
          $$VoiceProfilesTableCreateCompanionBuilder,
          $$VoiceProfilesTableUpdateCompanionBuilder,
          (
            VoiceProfile,
            BaseReferences<_$AppDatabase, $VoiceProfilesTable, VoiceProfile>,
          ),
          VoiceProfile,
          PrefetchHooks Function()
        > {
  $$VoiceProfilesTableTableManager(_$AppDatabase db, $VoiceProfilesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$VoiceProfilesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$VoiceProfilesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$VoiceProfilesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<int> colorIndex = const Value.absent(),
                Value<int> sortOrder = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => VoiceProfilesCompanion(
                id: id,
                name: name,
                colorIndex: colorIndex,
                sortOrder: sortOrder,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                Value<int> colorIndex = const Value.absent(),
                Value<int> sortOrder = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => VoiceProfilesCompanion.insert(
                id: id,
                name: name,
                colorIndex: colorIndex,
                sortOrder: sortOrder,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$VoiceProfilesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $VoiceProfilesTable,
      VoiceProfile,
      $$VoiceProfilesTableFilterComposer,
      $$VoiceProfilesTableOrderingComposer,
      $$VoiceProfilesTableAnnotationComposer,
      $$VoiceProfilesTableCreateCompanionBuilder,
      $$VoiceProfilesTableUpdateCompanionBuilder,
      (
        VoiceProfile,
        BaseReferences<_$AppDatabase, $VoiceProfilesTable, VoiceProfile>,
      ),
      VoiceProfile,
      PrefetchHooks Function()
    >;
typedef $$VoiceProfileClipsTableCreateCompanionBuilder =
    VoiceProfileClipsCompanion Function({
      required String id,
      required String profileId,
      required String fileName,
      required int durationMs,
      required VoiceClipSource source,
      Value<String?> recordingId,
      Value<String?> sourceTitle,
      Value<int?> sourceStartMs,
      Value<int> orderIndex,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });
typedef $$VoiceProfileClipsTableUpdateCompanionBuilder =
    VoiceProfileClipsCompanion Function({
      Value<String> id,
      Value<String> profileId,
      Value<String> fileName,
      Value<int> durationMs,
      Value<VoiceClipSource> source,
      Value<String?> recordingId,
      Value<String?> sourceTitle,
      Value<int?> sourceStartMs,
      Value<int> orderIndex,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });

class $$VoiceProfileClipsTableFilterComposer
    extends Composer<_$AppDatabase, $VoiceProfileClipsTable> {
  $$VoiceProfileClipsTableFilterComposer({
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

  ColumnFilters<String> get profileId => $composableBuilder(
    column: $table.profileId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get fileName => $composableBuilder(
    column: $table.fileName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnWithTypeConverterFilters<VoiceClipSource, VoiceClipSource, String>
  get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnWithTypeConverterFilters(column),
  );

  ColumnFilters<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sourceTitle => $composableBuilder(
    column: $table.sourceTitle,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sourceStartMs => $composableBuilder(
    column: $table.sourceStartMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get orderIndex => $composableBuilder(
    column: $table.orderIndex,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$VoiceProfileClipsTableOrderingComposer
    extends Composer<_$AppDatabase, $VoiceProfileClipsTable> {
  $$VoiceProfileClipsTableOrderingComposer({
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

  ColumnOrderings<String> get profileId => $composableBuilder(
    column: $table.profileId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get fileName => $composableBuilder(
    column: $table.fileName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sourceTitle => $composableBuilder(
    column: $table.sourceTitle,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sourceStartMs => $composableBuilder(
    column: $table.sourceStartMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get orderIndex => $composableBuilder(
    column: $table.orderIndex,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$VoiceProfileClipsTableAnnotationComposer
    extends Composer<_$AppDatabase, $VoiceProfileClipsTable> {
  $$VoiceProfileClipsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get profileId =>
      $composableBuilder(column: $table.profileId, builder: (column) => column);

  GeneratedColumn<String> get fileName =>
      $composableBuilder(column: $table.fileName, builder: (column) => column);

  GeneratedColumn<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => column,
  );

  GeneratedColumnWithTypeConverter<VoiceClipSource, String> get source =>
      $composableBuilder(column: $table.source, builder: (column) => column);

  GeneratedColumn<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get sourceTitle => $composableBuilder(
    column: $table.sourceTitle,
    builder: (column) => column,
  );

  GeneratedColumn<int> get sourceStartMs => $composableBuilder(
    column: $table.sourceStartMs,
    builder: (column) => column,
  );

  GeneratedColumn<int> get orderIndex => $composableBuilder(
    column: $table.orderIndex,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$VoiceProfileClipsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $VoiceProfileClipsTable,
          ProfileClip,
          $$VoiceProfileClipsTableFilterComposer,
          $$VoiceProfileClipsTableOrderingComposer,
          $$VoiceProfileClipsTableAnnotationComposer,
          $$VoiceProfileClipsTableCreateCompanionBuilder,
          $$VoiceProfileClipsTableUpdateCompanionBuilder,
          (
            ProfileClip,
            BaseReferences<_$AppDatabase, $VoiceProfileClipsTable, ProfileClip>,
          ),
          ProfileClip,
          PrefetchHooks Function()
        > {
  $$VoiceProfileClipsTableTableManager(
    _$AppDatabase db,
    $VoiceProfileClipsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$VoiceProfileClipsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$VoiceProfileClipsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$VoiceProfileClipsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> profileId = const Value.absent(),
                Value<String> fileName = const Value.absent(),
                Value<int> durationMs = const Value.absent(),
                Value<VoiceClipSource> source = const Value.absent(),
                Value<String?> recordingId = const Value.absent(),
                Value<String?> sourceTitle = const Value.absent(),
                Value<int?> sourceStartMs = const Value.absent(),
                Value<int> orderIndex = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => VoiceProfileClipsCompanion(
                id: id,
                profileId: profileId,
                fileName: fileName,
                durationMs: durationMs,
                source: source,
                recordingId: recordingId,
                sourceTitle: sourceTitle,
                sourceStartMs: sourceStartMs,
                orderIndex: orderIndex,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String profileId,
                required String fileName,
                required int durationMs,
                required VoiceClipSource source,
                Value<String?> recordingId = const Value.absent(),
                Value<String?> sourceTitle = const Value.absent(),
                Value<int?> sourceStartMs = const Value.absent(),
                Value<int> orderIndex = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => VoiceProfileClipsCompanion.insert(
                id: id,
                profileId: profileId,
                fileName: fileName,
                durationMs: durationMs,
                source: source,
                recordingId: recordingId,
                sourceTitle: sourceTitle,
                sourceStartMs: sourceStartMs,
                orderIndex: orderIndex,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$VoiceProfileClipsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $VoiceProfileClipsTable,
      ProfileClip,
      $$VoiceProfileClipsTableFilterComposer,
      $$VoiceProfileClipsTableOrderingComposer,
      $$VoiceProfileClipsTableAnnotationComposer,
      $$VoiceProfileClipsTableCreateCompanionBuilder,
      $$VoiceProfileClipsTableUpdateCompanionBuilder,
      (
        ProfileClip,
        BaseReferences<_$AppDatabase, $VoiceProfileClipsTable, ProfileClip>,
      ),
      ProfileClip,
      PrefetchHooks Function()
    >;
typedef $$HeldTranscriptsTableCreateCompanionBuilder =
    HeldTranscriptsCompanion Function({
      required String recordingId,
      required String held,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });
typedef $$HeldTranscriptsTableUpdateCompanionBuilder =
    HeldTranscriptsCompanion Function({
      Value<String> recordingId,
      Value<String> held,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });

class $$HeldTranscriptsTableFilterComposer
    extends Composer<_$AppDatabase, $HeldTranscriptsTable> {
  $$HeldTranscriptsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get held => $composableBuilder(
    column: $table.held,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$HeldTranscriptsTableOrderingComposer
    extends Composer<_$AppDatabase, $HeldTranscriptsTable> {
  $$HeldTranscriptsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get held => $composableBuilder(
    column: $table.held,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$HeldTranscriptsTableAnnotationComposer
    extends Composer<_$AppDatabase, $HeldTranscriptsTable> {
  $$HeldTranscriptsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get recordingId => $composableBuilder(
    column: $table.recordingId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get held =>
      $composableBuilder(column: $table.held, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$HeldTranscriptsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $HeldTranscriptsTable,
          HeldTranscript,
          $$HeldTranscriptsTableFilterComposer,
          $$HeldTranscriptsTableOrderingComposer,
          $$HeldTranscriptsTableAnnotationComposer,
          $$HeldTranscriptsTableCreateCompanionBuilder,
          $$HeldTranscriptsTableUpdateCompanionBuilder,
          (
            HeldTranscript,
            BaseReferences<
              _$AppDatabase,
              $HeldTranscriptsTable,
              HeldTranscript
            >,
          ),
          HeldTranscript,
          PrefetchHooks Function()
        > {
  $$HeldTranscriptsTableTableManager(
    _$AppDatabase db,
    $HeldTranscriptsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HeldTranscriptsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HeldTranscriptsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$HeldTranscriptsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> recordingId = const Value.absent(),
                Value<String> held = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => HeldTranscriptsCompanion(
                recordingId: recordingId,
                held: held,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String recordingId,
                required String held,
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => HeldTranscriptsCompanion.insert(
                recordingId: recordingId,
                held: held,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$HeldTranscriptsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $HeldTranscriptsTable,
      HeldTranscript,
      $$HeldTranscriptsTableFilterComposer,
      $$HeldTranscriptsTableOrderingComposer,
      $$HeldTranscriptsTableAnnotationComposer,
      $$HeldTranscriptsTableCreateCompanionBuilder,
      $$HeldTranscriptsTableUpdateCompanionBuilder,
      (
        HeldTranscript,
        BaseReferences<_$AppDatabase, $HeldTranscriptsTable, HeldTranscript>,
      ),
      HeldTranscript,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$RecordingsTableTableManager get recordings =>
      $$RecordingsTableTableManager(_db, _db.recordings);
  $$TranscriptsTableTableManager get transcripts =>
      $$TranscriptsTableTableManager(_db, _db.transcripts);
  $$TranscriptSegmentsTableTableManager get transcriptSegments =>
      $$TranscriptSegmentsTableTableManager(_db, _db.transcriptSegments);
  $$ChatMessagesTableTableManager get chatMessages =>
      $$ChatMessagesTableTableManager(_db, _db.chatMessages);
  $$UsageLogsTableTableManager get usageLogs =>
      $$UsageLogsTableTableManager(_db, _db.usageLogs);
  $$RecordingTagsTableTableManager get recordingTags =>
      $$RecordingTagsTableTableManager(_db, _db.recordingTags);
  $$LibraryThreadsTableTableManager get libraryThreads =>
      $$LibraryThreadsTableTableManager(_db, _db.libraryThreads);
  $$LibraryMessagesTableTableManager get libraryMessages =>
      $$LibraryMessagesTableTableManager(_db, _db.libraryMessages);
  $$VoiceProfilesTableTableManager get voiceProfiles =>
      $$VoiceProfilesTableTableManager(_db, _db.voiceProfiles);
  $$VoiceProfileClipsTableTableManager get voiceProfileClips =>
      $$VoiceProfileClipsTableTableManager(_db, _db.voiceProfileClips);
  $$HeldTranscriptsTableTableManager get heldTranscripts =>
      $$HeldTranscriptsTableTableManager(_db, _db.heldTranscripts);
}
