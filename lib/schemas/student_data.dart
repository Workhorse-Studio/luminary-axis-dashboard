part of axis_dashboard;

enum StudentLevel {
  secondary1('Secondary 1'),
  secondary2('Secondary 2'),
  secondary3('Secondary 3'),
  secondary4('Secondary 4'),
  secondary5('Secondary 5'),
  jc1('JC1'),
  jc2('JC2'),
  ib5('IB5'),
  ib6('IB6');

  const StudentLevel(this.label);

  final String label;

  static StudentLevel? tryParse(Object? value) {
    final normalized = switch (value) {
      StudentLevel level => level.label,
      String text => text.trim().toUpperCase(),
      _ => null,
    };
    return switch (normalized) {
      'SECONDARY 1' || 'SEC 1' || 'S1' => StudentLevel.secondary1,
      'SECONDARY 2' || 'SEC 2' || 'S2' => StudentLevel.secondary2,
      'SECONDARY 3' || 'SEC 3' || 'S3' => StudentLevel.secondary3,
      'SECONDARY 4' || 'SEC 4' || 'S4' => StudentLevel.secondary4,
      'SECONDARY 5' || 'SEC 5' || 'S5' => StudentLevel.secondary5,
      'JC1' || 'J1' => StudentLevel.jc1,
      'JC2' || 'J2' => StudentLevel.jc2,
      'IB5' => StudentLevel.ib5,
      'IB6' => StudentLevel.ib6,
      _ => null,
    };
  }

  static StudentLevel parse(Object? value) =>
      tryParse(value) ??
      (throw FormatException('Invalid student level: $value'));

  bool get isSecondary => switch (this) {
    StudentLevel.secondary1 ||
    StudentLevel.secondary2 ||
    StudentLevel.secondary3 ||
    StudentLevel.secondary4 ||
    StudentLevel.secondary5 => true,
    _ => false,
  };

  /// Returns the rate for a class at [activeClassCount] before it is added.
  /// The third and subsequent classes retain the existing half-rate policy.
  double sessionRateForClassIndex(int activeClassCount) {
    if (activeClassCount < 0) {
      throw ArgumentError.value(
        activeClassCount,
        'activeClassCount',
        'must be >= 0',
      );
    }
    final standardRate = isSecondary ? 80.0 : 95.0;
    return activeClassCount < 2 ? standardRate : standardRate / 2;
  }
}

class StudentData extends JSONSerialisable {
  final String role;
  final String name;

  /// Maps a term's index to the student's primary invoice for that term.
  final List<String?> invoiceIds;

  /// Maps a term's name to further invoices for that term, oldest first.
  ///
  /// Sessions allocated after the primary invoice was sent are billed on a
  /// supplemental invoice instead of rewriting the sent one.
  final Map<String, List<String>> supplementalInvoiceIds;
  final String studentContactNo;
  final String parentName;
  final String parentContactNo;
  final String email;
  final Map<String, bool> withdrawn;
  final String address;
  final String postalCode;
  final String school;
  final String subjectCombi;
  final StudentLevel? level;
  final String? referralCode;

  /// Whether the one-time registration fee has been included on an invoice.
  final bool registrationFeeInvoiced;

  /// Milliseconds since epoch when the student was approved and onboarded.
  ///
  /// This is nullable only so student documents created before this field was
  /// introduced remain readable until the backfill migration is applied.
  final int? onboardedAt;

  const StudentData({
    required this.role,
    required this.name,
    required this.email,
    required this.invoiceIds,
    this.supplementalInvoiceIds = const {},
    required this.studentContactNo,
    required this.parentContactNo,
    required this.parentName,
    required this.withdrawn,
    required this.address,
    required this.postalCode,
    required this.school,
    required this.subjectCombi,
    this.level,
    this.referralCode,
    this.registrationFeeInvoiced = false,
    this.onboardedAt,
  });

  StudentData.fromJson(JSON json)
    : role = json['role'] as String,
      studentContactNo = normalizeContactNumber(json['studentContactNo']),
      invoiceIds = (json['invoiceIds'] as List).cast(),
      supplementalInvoiceIds =
          (json['supplementalInvoiceIds'] as Map?)?.map(
            (k, v) => MapEntry(k as String, (v as List).cast<String>()),
          ) ??
          const {},
      email = json['email'] as String,
      parentName = json['parentName'] as String,
      parentContactNo = normalizeContactNumber(json['parentContactNo']),
      address = json['address'] as String,
      postalCode = normalizePostalCode(json['postalCode']),
      school = json['school'] as String,
      subjectCombi = json['subjectCombi'] as String,
      level = StudentLevel.tryParse(json['level']),
      referralCode = json['referralCode'] as String?,
      registrationFeeInvoiced =
          json['registrationFeeInvoiced'] as bool? ?? false,
      onboardedAt = (json['onboardedAt'] as num?)?.toInt(),
      withdrawn = (json['withdrawn'] as Map).map(
        (k, v) => MapEntry(k as String, v as bool),
      ),
      name = json['name'] as String;

  @override
  JSON toJson() => {
    'role': role,
    'name': name,
    'email': email,
    'invoiceIds': invoiceIds,
    if (supplementalInvoiceIds.isNotEmpty)
      'supplementalInvoiceIds': supplementalInvoiceIds,
    'studentContactNo': studentContactNo,
    'parentName': parentName,
    'parentContactNo': parentContactNo,
    'withdrawn': withdrawn,
    'address': address,
    'school': school,
    'postalCode': postalCode,
    'subjectCombi': subjectCombi,
    if (level != null) 'level': level!.label,
    'referralCode': referralCode,
    'registrationFeeInvoiced': registrationFeeInvoiced,
    if (onboardedAt != null) 'onboardedAt': onboardedAt,
  };

  /// Every invoice linked to the term, primary first.
  List<String> invoiceIdsForTerm(int termIndex, String termName) => [
    if (termIndex < invoiceIds.length && invoiceIds[termIndex] != null)
      invoiceIds[termIndex]!,
    ...?supplementalInvoiceIds[termName],
  ];
}
