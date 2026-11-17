part of axis_dashboard;

typedef ExistingStudentOnboardingResult = ({bool isDone, String? errorMessage});

typedef ExistingStudentOnboardingSubmitter =
    Future<ExistingStudentOnboardingResult> Function({
      required String studentName,
      required String studentContactNo,
      required List<String> classes,
      String? studentLevel,
    });

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({this.existingStudentSubmitter, super.key});

  final ExistingStudentOnboardingSubmitter? existingStudentSubmitter;

  @override
  State<StatefulWidget> createState() => OnboardingPageState();
}

class OnboardingPageState extends State<OnboardingPage> {
  late final Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>>
  classTemplatesFuture;
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> newSignupSelections =
      [];
  final List<QueryDocumentSnapshot<Map<String, dynamic>>>
  existingStudentSelections = [];
  List<QueryDocumentSnapshot<Map<String, dynamic>>> get selections =>
      newSignupSelections;
  StudentLevel? selectedLevel;
  StudentLevel? existingStudentLevel;
  bool isSubmittingExistingStudent = false;
  bool isSubmittingNewSignup = false;
  int _newSignupFormGeneration = 0;

  final TextEditingController nameController = TextEditingController(),
      hpController = TextEditingController(),
      parentsNameController = TextEditingController(),
      parentsHpController = TextEditingController(),
      schoolController = TextEditingController(),
      addressController = TextEditingController(),
      postalCodeController = TextEditingController(),
      subjectCombi = TextEditingController(),
      referralCodeController = TextEditingController(),
      emailController = TextEditingController(),
      existingNameController = TextEditingController(),
      existingContactController = TextEditingController();

  @override
  void initState() {
    super.initState();
    classTemplatesFuture = (() async =>
        (await firestore.collection('templates').get()).docs)();
  }

  @override
  void dispose() {
    nameController.dispose();
    hpController.dispose();
    parentsNameController.dispose();
    parentsHpController.dispose();
    schoolController.dispose();
    addressController.dispose();
    postalCodeController.dispose();
    subjectCombi.dispose();
    referralCodeController.dispose();
    emailController.dispose();
    existingNameController.dispose();
    existingContactController.dispose();
    super.dispose();
  }

  OnboardingStudentData? buildSubmission() {
    final level = selectedLevel;
    if (level == null) return null;
    return OnboardingStudentData(
      studentContactNo: hpController.text,
      studentName: nameController.text,
      email: emailController.text,
      parentContactNo: parentsHpController.text,
      parentName: parentsNameController.text,
      school: schoolController.text,
      address: addressController.text,
      postalCode: postalCodeController.text,
      subjectCombi: subjectCombi.text,
      level: level,
      referralCode: referralCodeController.text,
      classes: newSignupSelections.map((selection) => selection.id).toList(),
    );
  }

  Future<void> submitOnboarding() async {
    if (isSubmittingNewSignup) return;
    final submission = buildSubmission();
    if (submission == null) {
      _showMessage('Select the student level.');
      return;
    }
    final validationError = submission.validationError;
    if (validationError != null) {
      _showMessage(validationError);
      return;
    }

    String? clientCaseId;
    setState(() => isSubmittingNewSignup = true);
    try {
      await runArmTrackedAction<void>(
        feature: 'student_onboarding',
        operation: 'submit_pending_onboarding',
        severity: ArmSeverity.moderate,
        category: 'data_integrity',
        captureScreenshot: true,
        tags: <String, dynamic>{
          'selectedClassCount': submission.classes.length,
          'studentLevel': submission.level.label,
        },
        recoverySnapshotBuilder: () => <String, dynamic>{
          'studentName': submission.studentName.trim(),
          'email': submission.email.trim(),
          'parentName': submission.parentName.trim(),
          'studentLevel': submission.level.label,
          'selectedClassIds': submission.classes,
        },
        onReported: (result) {
          clientCaseId = result.caseId;
        },
        action: () async {
          await firestore
              .collection('global')
              .doc('state')
              .collection('pendingOnboarding')
              .add(submission.toJson());
        },
      );
    } catch (_) {
      if (mounted) {
        setState(() => isSubmittingNewSignup = false);
        showArmSnackBar(
          context,
          'Failed to submit onboarding information.',
          caseId: clientCaseId,
        );
      }
      return;
    }
    if (!mounted) return;
    // Clearing the form stops a second click sending the same signup again.
    _clearNewSignupForm();
    setState(() => isSubmittingNewSignup = false);
    _showMessage(
      "Onboarding information submitted for admin's review successfully.",
    );
  }

  void _clearNewSignupForm() {
    for (final controller in [
      nameController,
      hpController,
      parentsNameController,
      parentsHpController,
      schoolController,
      addressController,
      postalCodeController,
      subjectCombi,
      referralCodeController,
      emailController,
    ]) {
      controller.clear();
    }
    newSignupSelections.clear();
    selectedLevel = null;
    _newSignupFormGeneration++;
  }

  String? _existingStudentValidationError() {
    final name = existingNameController.text.trim();
    final contact = existingContactController.text.trim();
    if (name.isEmpty) return "Enter the student's full name.";
    if (contact.isEmpty) return "Enter the student's contact number.";
    if (name.length > 200) return "The student's full name is too long.";
    if (contact.length > 50) {
      return "The student's contact number is too long.";
    }
    if (existingStudentSelections.isEmpty) {
      return 'Select at least one subject.';
    }
    if (existingStudentSelections.length >
        OnboardingStudentData.maximumClassCount) {
      return 'Select no more than '
          '${OnboardingStudentData.maximumClassCount} subjects.';
    }
    return null;
  }

  Future<ExistingStudentOnboardingResult> _defaultExistingStudentSubmitter({
    required String studentName,
    required String studentContactNo,
    required List<String> classes,
    String? studentLevel,
  }) async {
    // FlutterFire's callable serializer has crashed in optimized dart2js
    // builds with `Int64 accessor not supported by dart2js`. Use the callable
    // wire protocol directly so release builds behave like debug builds.
    final response = await http.post(
      Uri.parse(
        'https://asia-southeast1-luminary-axis-dashboard.cloudfunctions.net/'
        'submitExistingStudentOnboarding',
      ),
      headers: const <String, String>{'Content-Type': 'application/json'},
      body: jsonEncode(<String, Object>{
        'data': <String, Object>{
          'studentName': studentName,
          'studentContactNo': studentContactNo,
          'classes': classes,
          if (studentLevel != null) 'studentLevel': studentLevel,
        },
      }),
    );
    final envelope = jsonDecode(response.body);
    if (envelope is! Map) {
      throw const FormatException('Invalid onboarding response.');
    }
    if (response.statusCode != 200) {
      final error = envelope['error'];
      return (
        isDone: false,
        errorMessage: error is Map && error['message'] is String
            ? error['message'] as String
            : 'Unable to process the onboarding request.',
      );
    }
    final data = envelope['result'];
    if (data is! Map) {
      throw const FormatException('Invalid onboarding result.');
    }
    return switch (data['status']) {
      'done' => (isDone: true, errorMessage: null),
      'error' => (
        isDone: false,
        errorMessage:
            data['message'] as String? ??
            'Unable to process the onboarding request.',
      ),
      _ => throw StateError('Unexpected existing-student onboarding result.'),
    };
  }

  Future<void> submitExistingStudentOnboarding() async {
    final validationError = _existingStudentValidationError();
    if (validationError != null) {
      _showMessage(validationError);
      return;
    }
    setState(() => isSubmittingExistingStudent = true);
    String? clientCaseId;
    try {
      late final ExistingStudentOnboardingResult result;
      await runArmTrackedAction<void>(
        feature: 'student_onboarding',
        operation: 'submit_existing_student_onboarding',
        severity: ArmSeverity.moderate,
        category: 'data_integrity',
        captureScreenshot: true,
        tags: <String, dynamic>{
          'selectedClassCount': existingStudentSelections.length,
        },
        recoverySnapshotBuilder: () => <String, dynamic>{
          'selectedClassIds': existingStudentSelections
              .map((selection) => selection.id)
              .toList(),
        },
        onReported: (report) {
          clientCaseId = report.caseId;
        },
        action: () async {
          result =
              await (widget.existingStudentSubmitter ??
                  _defaultExistingStudentSubmitter)(
                studentName: existingNameController.text.trim(),
                studentContactNo: existingContactController.text.trim(),
                classes: existingStudentSelections
                    .map((selection) => selection.id)
                    .toList(),
                studentLevel: existingStudentLevel?.label,
              );
        },
      );
      if (!mounted) return;
      if (!result.isDone) {
        _showMessage(
          result.errorMessage ?? 'Unable to process the onboarding request.',
        );
        return;
      }
      existingNameController.clear();
      existingContactController.clear();
      existingStudentSelections.clear();
      existingStudentLevel = null;
      _showMessage('Done');
    } catch (_) {
      if (mounted) {
        showArmSnackBar(
          context,
          'Unable to process the onboarding request.',
          caseId: clientCaseId,
        );
      }
    } finally {
      if (mounted) setState(() => isSubmittingExistingStudent = false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  TextStyle get _fieldLabelStyle => heading3.copyWith(
    color: AxisColors.lilacPurple50.withValues(alpha: 0.9),
  );

  Widget _textField({
    required String label,
    required TextEditingController controller,
    Key? key,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: _fieldLabelStyle),
      const SizedBox(height: 10),
      TextField(key: key, controller: controller, style: body2),
    ],
  );

  Widget _pairedFields(Widget first, Widget second) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth < 720) {
        return Column(
          children: [first, const SizedBox(height: 30), second],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: first),
          const SizedBox(width: 30),
          Expanded(child: second),
        ],
      );
    },
  );

  Widget _subjectSelections({
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> templates,
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> selections,
    required String keyPrefix,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Select your subjects', style: _fieldLabelStyle),
      const SizedBox(height: 10),
      for (final template in templates)
        Row(
          children: [
            Checkbox(
              key: ValueKey('$keyPrefix-${template.id}'),
              value: selections.any(
                (selection) => selection.id == template.id,
              ),
              onChanged: (selected) {
                if (selected == null) return;
                setState(() {
                  if (selected) {
                    selections.add(template);
                  } else {
                    selections.removeWhere(
                      (selection) => selection.id == template.id,
                    );
                  }
                });
              },
            ),
            const SizedBox(width: 8),
            Text(
              ClassTemplate.fromJson(template.data()).className,
              style: body2,
            ),
          ],
        ),
    ],
  );

  Widget _newSignupsForm(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> templates,
  ) => SingleChildScrollView(
    key: const PageStorageKey('new-signups-form'),
    padding: const EdgeInsets.only(top: 36, bottom: 60),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _pairedFields(
          _textField(label: 'Full Name', controller: nameController),
          _textField(
            label: 'Student Contact Number',
            controller: hpController,
          ),
        ),
        const SizedBox(height: 30),
        _pairedFields(
          _textField(
            label: 'Invoicing Email',
            controller: emailController,
          ),
          _textField(label: 'School Name', controller: schoolController),
        ),
        const SizedBox(height: 30),
        _pairedFields(
          _textField(
            label: "Parent's Name",
            controller: parentsNameController,
          ),
          _textField(
            label: "Parent's Contact Number",
            controller: parentsHpController,
          ),
        ),
        const SizedBox(height: 30),
        _pairedFields(
          _textField(label: 'Full Address', controller: addressController),
          _textField(
            label: 'Postal Code',
            controller: postalCodeController,
          ),
        ),
        const SizedBox(height: 30),
        Text('Student Level', style: _fieldLabelStyle),
        const SizedBox(height: 10),
        // Rebuilt from scratch when the form is cleared, since the field keeps
        // its own selection otherwise.
        KeyedSubtree(
          key: ValueKey('new-signup-level-$_newSignupFormGeneration'),
          child: DropdownButtonFormField<StudentLevel>(
            key: const Key('onboarding-student-level'),
            initialValue: selectedLevel,
            decoration: const InputDecoration(hintText: 'Select level'),
            dropdownColor: AxisColors.blackPurple30,
            style: body2,
            items: [
              for (final level in StudentLevel.values)
                DropdownMenuItem(value: level, child: Text(level.label)),
            ],
            onChanged: (level) => setState(() => selectedLevel = level),
          ),
        ),
        const SizedBox(height: 30),
        _textField(
          label: 'Subject Combination',
          controller: subjectCombi,
        ),
        const SizedBox(height: 30),
        _textField(
          label: 'Referral Code (Optional)',
          controller: referralCodeController,
        ),
        const SizedBox(height: 30),
        _subjectSelections(
          templates: templates,
          selections: newSignupSelections,
          keyPrefix: 'new-signup-subject',
        ),
        const SizedBox(height: 30),
        AxisButton.text(
          key: const Key('new-signup-submit'),
          width: 160,
          onPressed: isSubmittingNewSignup ? null : submitOnboarding,
          isHighlighted: true,
          label: isSubmittingNewSignup ? 'Submitting...' : 'Submit',
        ),
      ],
    ),
  );

  Widget _existingStudentsForm(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> templates,
  ) => SingleChildScrollView(
    key: const PageStorageKey('existing-students-form'),
    padding: const EdgeInsets.only(top: 36, bottom: 60),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _pairedFields(
          _textField(
            key: const Key('existing-student-name'),
            label: 'Full Name',
            controller: existingNameController,
          ),
          _textField(
            key: const Key('existing-student-contact'),
            label: 'Student Contact Number',
            controller: existingContactController,
          ),
        ),
        const SizedBox(height: 30),
        Text(
          'Student Level (only needed for legacy profiles)',
          style: _fieldLabelStyle,
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<StudentLevel>(
          key: const Key('existing-student-level'),
          initialValue: existingStudentLevel,
          decoration: const InputDecoration(hintText: 'Select level if known'),
          dropdownColor: AxisColors.blackPurple30,
          style: body2,
          items: [
            for (final level in StudentLevel.values)
              DropdownMenuItem(value: level, child: Text(level.label)),
          ],
          onChanged: (level) => setState(() => existingStudentLevel = level),
        ),
        const SizedBox(height: 30),
        _subjectSelections(
          templates: templates,
          selections: existingStudentSelections,
          keyPrefix: 'existing-student-subject',
        ),
        const SizedBox(height: 30),
        AxisButton.text(
          key: const Key('existing-student-submit'),
          width: 160,
          onPressed: isSubmittingExistingStudent
              ? null
              : submitExistingStudentOnboarding,
          isHighlighted: true,
          label: isSubmittingExistingStudent ? 'Submitting...' : 'Submit',
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: AxisColors.blackPurple50,
        body: LayoutBuilder(
          builder: (context, constraints) {
            final horizontalPadding = constraints.maxWidth >= 1200
                ? 260.0
                : constraints.maxWidth >= 720
                ? 80.0
                : 24.0;
            return Padding(
              padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
              child: FutureBuilderTemplate(
                future: classTemplatesFuture,
                builder: (context, snapshot) => Theme(
                  data: ThemeData(
                    inputDecorationTheme: InputDecorationTheme(
                      focusedBorder: OutlineInputBorder(
                        borderSide: BorderSide(
                          color: AxisColors.lilacPurple20,
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderSide: BorderSide(
                          color: AxisColors.lilacPurple50.withValues(
                            alpha: 0.7,
                          ),
                        ),
                      ),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 64),
                      Text('Student Onboarding Form', style: heading1),
                      const SizedBox(height: 28),
                      TabBar(
                        isScrollable: true,
                        tabAlignment: TabAlignment.start,
                        labelColor: AxisColors.lilacPurple20,
                        unselectedLabelColor: AxisColors.white50.withValues(
                          alpha: 0.5,
                        ),
                        indicatorColor: AxisColors.lilacPurple20,
                        labelStyle: heading3,
                        tabs: const [
                          Tab(text: 'New Signups'),
                          Tab(text: 'Existing Students'),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Expanded(
                        child: TabBarView(
                          children: [
                            _newSignupsForm(snapshot.data!),
                            _existingStudentsForm(snapshot.data!),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
