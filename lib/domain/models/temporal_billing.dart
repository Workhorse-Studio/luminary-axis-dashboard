part of axis_dashboard;

/// A half-open effective-time interval: [validFrom, validTo).
///
/// A null [validTo] is the only representation of an open-ended interval.
class EffectiveInterval {
  EffectiveInterval({required this.validFrom, this.validTo})
    : assert(validTo == null || !validTo.isBefore(validFrom));

  final DateTime validFrom;
  final DateTime? validTo;

  bool contains(DateTime instant) =>
      !instant.isBefore(validFrom) &&
      (validTo == null || instant.isBefore(validTo!));

  JSON toJson() => <String, Object?>{
    'validFrom': Timestamp.fromDate(validFrom),
    'validTo': validTo == null ? null : Timestamp.fromDate(validTo!),
  };

  factory EffectiveInterval.fromJson(JSON json) => EffectiveInterval(
    validFrom: _temporalDate(json['validFrom'], field: 'validFrom'),
    validTo: _temporalNullableDate(json['validTo'], field: 'validTo'),
  );
}

class StudentProfileUpdate {
  const StudentProfileUpdate({
    required this.name,
    required this.email,
    required this.studentContactNo,
    required this.parentName,
    required this.parentContactNo,
    required this.address,
    required this.postalCode,
    required this.school,
    required this.subjectCombi,
    required this.level,
  });

  final String name;
  final String email;
  final String studentContactNo;
  final String parentName;
  final String parentContactNo;
  final String address;
  final String postalCode;
  final String school;
  final String subjectCombi;
  final StudentLevel level;

  JSON toJson() => <String, Object?>{
    'name': name.trim(),
    'email': email.trim(),
    'studentContactNo': normalizeContactNumber(studentContactNo),
    'parentName': parentName.trim(),
    'parentContactNo': normalizeContactNumber(parentContactNo),
    'address': address.trim(),
    'postalCode': normalizePostalCode(postalCode),
    'school': school.trim(),
    'subjectCombi': subjectCombi.trim(),
    'level': level.label,
  };
}

/// Moves a student from one class to another class of any subject, carrying
/// over the current term's allocated sessions.
class StudentClassMove {
  const StudentClassMove({required this.fromClassId, required this.toClassId});

  final String fromClassId;
  final String toClassId;
}

class ClassTeacherAssignment extends JSONSerialisable {
  const ClassTeacherAssignment({
    required this.classId,
    required this.teacherId,
    required this.interval,
    required this.active,
    required this.recordedAt,
    required this.recordedBy,
    this.inferred = false,
  });

  final String classId;
  final String teacherId;
  final EffectiveInterval interval;
  final bool active;
  final DateTime recordedAt;
  final String? recordedBy;
  final bool inferred;

  factory ClassTeacherAssignment.fromJson(JSON json) => ClassTeacherAssignment(
    classId: json['classId'] as String,
    teacherId: json['teacherId'] as String,
    interval: EffectiveInterval.fromJson(json),
    active: json['active'] as bool? ?? json['validTo'] == null,
    recordedAt: _temporalDate(json['recordedAt'], field: 'recordedAt'),
    recordedBy: json['recordedBy'] as String?,
    inferred: json['inferred'] as bool? ?? false,
  );

  @override
  JSON toJson() => <String, Object?>{
    'schemaVersion': 1,
    'classId': classId,
    'teacherId': teacherId,
    ...interval.toJson(),
    'active': active,
    'recordedAt': Timestamp.fromDate(recordedAt),
    'recordedBy': recordedBy,
    'inferred': inferred,
  };
}

DateTime _temporalDate(Object? value, {required String field}) =>
    _temporalNullableDate(value, field: field) ??
    (throw FormatException('Missing temporal field: $field'));

DateTime? _temporalNullableDate(Object? value, {required String field}) =>
    switch (value) {
      null => null,
      Timestamp timestamp => timestamp.toDate(),
      DateTime date => date,
      int milliseconds => DateTime.fromMillisecondsSinceEpoch(milliseconds),
      String text =>
        DateTime.tryParse(text) ??
            (throw FormatException('Invalid $field timestamp: $text')),
      _ => throw FormatException('Invalid $field value: $value'),
    };
