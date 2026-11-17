part of axis_dashboard;

class OnboardingStudentData extends JSONSerialisable {
  static const int maximumClassCount = 10;

  final String studentName;
  final String studentContactNo;
  final String parentName;
  final String parentContactNo;
  final String email;
  final String address;
  final String postalCode;
  final String school;
  final String subjectCombi;
  final StudentLevel level;
  final String? referralCode;
  final List<String> classes;

  const OnboardingStudentData({
    required this.studentContactNo,
    required this.studentName,
    required this.parentContactNo,
    required this.parentName,
    required this.email,
    required this.address,
    required this.postalCode,
    required this.school,
    required this.subjectCombi,
    required this.level,
    this.referralCode,
    required this.classes,
  });

  OnboardingStudentData.fromJson(JSON json)
    : studentContactNo = normalizeContactNumber(json['studentContactNo']),
      studentName = json['studentName'] as String,
      parentName = json['parentName'] as String,
      email = json['email'] as String,
      parentContactNo = normalizeContactNumber(json['parentContactNo']),
      address = json['address'] as String,
      postalCode = normalizePostalCode(json['postalCode']),
      school = json['school'] as String,
      classes = (json['classes'] as List).cast<String>().toList(),
      subjectCombi = json['subjectCombi'] as String,
      level = StudentLevel.parse(json['level']),
      referralCode = json['referralCode'] as String?;

  String? get validationError {
    final requiredFields = <String, String>{
      'full name': studentName,
      'student contact number': studentContactNo,
      'invoicing email': email,
      'parent name': parentName,
      'parent contact number': parentContactNo,
      'school': school,
      'address': address,
      'postal code': postalCode,
      'subject combination': subjectCombi,
    };
    for (final field in requiredFields.entries) {
      if (field.value.trim().isEmpty) {
        return 'Enter the student\'s ${field.key}.';
      }
    }
    final maximumLengths = <String, (String, int)>{
      'full name': (studentName, 200),
      'student contact number': (studentContactNo, 50),
      'invoicing email': (email, 320),
      'parent name': (parentName, 200),
      'parent contact number': (parentContactNo, 50),
      'school': (school, 200),
      'address': (address, 500),
      'postal code': (postalCode, 20),
      'subject combination': (subjectCombi, 500),
    };
    for (final field in maximumLengths.entries) {
      if (field.value.$1.trim().length > field.value.$2) {
        return 'The student\'s ${field.key} is too long.';
      }
    }
    if ((referralCode?.trim().length ?? 0) > 100) {
      return 'The referral code is too long.';
    }
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email.trim())) {
      return 'Enter a valid invoicing email address.';
    }
    if (classes.isEmpty) return 'Select at least one class.';
    if (classes.length > maximumClassCount) {
      return 'Select no more than $maximumClassCount classes.';
    }
    return null;
  }

  @override
  JSON toJson() => {
    'studentName': studentName.trim(),
    'studentContactNo': normalizeContactNumber(studentContactNo),
    'parentName': parentName.trim(),
    'email': email.trim(),
    'parentContactNo': normalizeContactNumber(parentContactNo),
    'address': address.trim(),
    'school': school.trim(),
    'postalCode': normalizePostalCode(postalCode),
    'subjectCombi': subjectCombi.trim(),
    'level': level.label,
    'referralCode': switch (referralCode?.trim()) {
      final referral? when referral.isNotEmpty => referral,
      _ => null,
    },
    'classes': classes.toSet().toList(growable: false),
  };
}
