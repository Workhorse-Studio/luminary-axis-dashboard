part of axis_dashboard;

class _StudentSessionHistoryItem {
  const _StudentSessionHistoryItem({
    required this.termName,
    required this.className,
    required this.sessions,
    required this.withdrawn,
  });

  final String termName;
  final String className;

  /// Null when the class has no allocation for the term yet.
  final int? sessions;
  final bool withdrawn;
}

class _StudentTeacherHistoryItem {
  const _StudentTeacherHistoryItem({
    required this.className,
    required this.teacherName,
    required this.validFrom,
    required this.validTo,
    required this.inferred,
  });

  final String className;
  final String teacherName;
  final DateTime validFrom;
  final DateTime? validTo;
  final bool inferred;
}

class _StudentHistory {
  const _StudentHistory({required this.sessions, required this.teachers});

  final List<_StudentSessionHistoryItem> sessions;
  final List<_StudentTeacherHistoryItem> teachers;
}

class _StudentInfoEditorData {
  const _StudentInfoEditorData({
    required this.classes,
    required this.templateNames,
    required this.staff,
    required this.staffNames,
  });

  final Map<String, ClassData> classes;
  final Map<String, String> templateNames;
  final Map<String, TeacherData> staff;
  final Map<String, String> staffNames;
}

/// One of the student's current classes, as edited in the dialog.
class _StudentClassDraft {
  _StudentClassDraft({
    required this.originalClassId,
    required this.templateId,
    required this.teacherId,
  }) : originalTemplateId = templateId,
       originalTeacherId = teacherId;

  final String originalClassId;
  final String originalTemplateId;
  final String? originalTeacherId;
  String templateId;
  String? teacherId;
}

class StudentInfoDialog extends StatefulWidget {
  final String studentId;
  final DocumentSnapshot<JSON> studentData;
  final Map<String, String> classIdToTeacherNameMap;

  const StudentInfoDialog({
    required this.studentId,
    required this.studentData,
    required this.classIdToTeacherNameMap,
    super.key,
  });

  @override
  State<StatefulWidget> createState() => StudentInfoDialogState();
}

class StudentInfoDialogState extends State<StudentInfoDialog> {
  late DocumentSnapshot<JSON> studentData;
  late final Map<String, String> classIdToTeacherNameMap;
  late StudentData originalStudent;
  late StudentLevel? selectedLevel;
  late final Map<String, TextEditingController> controllers;
  late Future<_StudentInfoEditorData> _editorFuture;
  late Future<_StudentHistory> _historyFuture;
  final Map<String, _StudentClassDraft> _classDrafts = {};

  @override
  void initState() {
    studentData = widget.studentData;
    classIdToTeacherNameMap = widget.classIdToTeacherNameMap;
    originalStudent = StudentData.fromJson(studentData.data()!);
    selectedLevel = originalStudent.level;
    controllers = {
      'name': TextEditingController(text: originalStudent.name),
      'email': TextEditingController(text: originalStudent.email),
      'studentContactNo': TextEditingController(
        text: originalStudent.studentContactNo,
      ),
      'parentName': TextEditingController(text: originalStudent.parentName),
      'parentContactNo': TextEditingController(
        text: originalStudent.parentContactNo,
      ),
      'address': TextEditingController(text: originalStudent.address),
      'postalCode': TextEditingController(text: originalStudent.postalCode),
      'school': TextEditingController(text: originalStudent.school),
      'subjectCombi': TextEditingController(
        text: originalStudent.subjectCombi,
      ),
    };
    _editorFuture = _loadEditorData();
    _historyFuture = _loadHistory();
    super.initState();
  }

  @override
  void dispose() {
    for (final controller in controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<_StudentInfoEditorData> _loadEditorData() async {
    final results = await Future.wait([
      classRosterRepository.activeClassIdsForStudent(studentData.id),
      firestore.collection('classes').get(),
      firestore.collection('templates').get(),
      firestore
          .collection('users')
          .where('role', whereIn: const ['teacher', 'admin'])
          .get(),
    ]);
    final activeClassIds = results[0] as Set<String>;
    final classDocuments = results[1] as QuerySnapshot<JSON>;
    final templateDocuments = results[2] as QuerySnapshot<JSON>;
    final staffDocuments = results[3] as QuerySnapshot<JSON>;
    final classes = <String, ClassData>{
      for (final document in classDocuments.docs)
        document.id: ClassData.fromJson(document.data()),
    };
    final staff = <String, TeacherData>{
      for (final document in staffDocuments.docs)
        document.id: TeacherData.fromJson(document.data()),
    };
    _classDrafts.clear();
    for (final classId in activeClassIds) {
      final classData = classes[classId];
      if (classData == null) continue;
      _classDrafts[classId] = _StudentClassDraft(
        originalClassId: classId,
        templateId: classData.templateReference,
        teacherId: staff.entries
            .where((entry) => entry.value.classIds.contains(classId))
            .map((entry) => entry.key)
            .firstOrNull,
      );
    }
    return _StudentInfoEditorData(
      classes: classes,
      templateNames: {
        for (final document in templateDocuments.docs)
          document.id: ClassTemplate.fromJson(document.data()).className,
      },
      staff: staff,
      staffNames: {
        for (final document in staffDocuments.docs)
          document.id: TeacherData.fromJson(document.data()).name,
      },
    );
  }

  String? _resolvedClassId(
    _StudentInfoEditorData editor,
    _StudentClassDraft draft,
  ) {
    final teacherId = draft.teacherId;
    if (teacherId == null) return null;
    final matches = editor.staff[teacherId]!.classIds.where(
      (classId) =>
          editor.classes[classId]?.templateReference == draft.templateId,
    );
    return matches.length == 1 ? matches.single : null;
  }

  bool _profileChanged() =>
      controllers['name']!.text.trim() != originalStudent.name ||
      controllers['email']!.text.trim() != originalStudent.email ||
      controllers['studentContactNo']!.text.trim() !=
          originalStudent.studentContactNo ||
      controllers['parentName']!.text.trim() != originalStudent.parentName ||
      controllers['parentContactNo']!.text.trim() !=
          originalStudent.parentContactNo ||
      controllers['address']!.text.trim() != originalStudent.address ||
      controllers['postalCode']!.text.trim() != originalStudent.postalCode ||
      controllers['school']!.text.trim() != originalStudent.school ||
      controllers['subjectCombi']!.text.trim() !=
          originalStudent.subjectCombi ||
      selectedLevel != originalStudent.level;

  List<StudentClassMove> _classMoves(_StudentInfoEditorData editor) =>
      <StudentClassMove>[
        for (final draft in _classDrafts.values)
          if (_resolvedClassId(editor, draft) case final classId?)
            if (classId != draft.originalClassId)
              StudentClassMove(
                fromClassId: draft.originalClassId,
                toClassId: classId,
              ),
      ];

  bool _hasChanges() =>
      _profileChanged() ||
      _classDrafts.values.any(
        (draft) =>
            draft.templateId != draft.originalTemplateId ||
            draft.teacherId != draft.originalTeacherId,
      );

  String? _validationError(_StudentInfoEditorData editor) {
    if (controllers.values.any(
      (controller) => controller.text.trim().isEmpty,
    )) {
      return 'All student information fields are required.';
    }
    if (!RegExp(
      r'^[^@\s]+@[^@\s]+\.[^@\s]+$',
    ).hasMatch(controllers['email']!.text.trim())) {
      return 'Enter a valid invoicing email address.';
    }
    if (selectedLevel == null) return 'Select a valid student level.';
    final resolved = <String>[];
    for (final draft in _classDrafts.values) {
      if (draft.teacherId == null) return 'Select a teacher for every subject.';
      final classId = _resolvedClassId(editor, draft);
      if (classId == null) {
        return 'The selected teacher does not have exactly one matching class.';
      }
      resolved.add(classId);
    }
    if (resolved.toSet().length != resolved.length) {
      return 'A student cannot be allocated to the same class twice.';
    }
    return null;
  }

  Future<void> _saveChanges(_StudentInfoEditorData editor) async {
    final error = _validationError(editor);
    if (error != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    try {
      await classRosterRepository.updateStudentInformation(
        studentId: widget.studentId,
        profile: StudentProfileUpdate(
          name: controllers['name']!.text,
          email: controllers['email']!.text,
          studentContactNo: controllers['studentContactNo']!.text,
          parentName: controllers['parentName']!.text,
          parentContactNo: controllers['parentContactNo']!.text,
          address: controllers['address']!.text,
          postalCode: controllers['postalCode']!.text,
          school: controllers['school']!.text,
          subjectCombi: controllers['subjectCombi']!.text,
          level: selectedLevel!,
        ),
        moves: _classMoves(editor),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save changes: $error')),
      );
    }
  }

  Widget _editableTextField(String label, String key, {double width = 310}) =>
      SizedBox(
        width: width,
        child: TextField(
          key: Key('student-info-$key'),
          controller: controllers[key],
          onChanged: (_) => setState(() {}),
          style: body2,
          decoration: InputDecoration(labelText: label),
        ),
      );

  /// Session allocations per term, from the documents Term Details edits,
  /// and the teachers of every class the student has been on the roster of.
  Future<_StudentHistory> _loadHistory() async {
    final results = await Future.wait([
      firestore.collection('global').doc('state').get(),
      firestore
          .collection('global')
          .doc('state')
          .collection('allocations')
          .get(),
      firestore
          .collection('classes')
          .where('students', arrayContains: studentData.id)
          .get(),
    ]);
    final globalState = GlobalState.fromJson(
      (results[0] as DocumentSnapshot<JSON>).data()!,
    );
    final allocationsByTerm = <String, TermAllocation>{
      for (final document in (results[1] as QuerySnapshot<JSON>).docs)
        document.id: TermAllocation.fromJson(document.data()),
    };
    final rosterClasses = <String, ClassData>{
      for (final document in (results[2] as QuerySnapshot<JSON>).docs)
        document.id: ClassData.fromJson(document.data()),
    };
    final withdrawn = StudentData.fromJson(studentData.data()!).withdrawn;

    final sessions = <_StudentSessionHistoryItem>[];
    for (final term in globalState.terms.reversed) {
      final allocation = allocationsByTerm[term.termName];
      for (final entry in rosterClasses.entries) {
        final count = allocation?.sessions[entry.key]?[studentData.id];
        if (count == null) continue;
        sessions.add(
          _StudentSessionHistoryItem(
            termName: term.termName,
            className: entry.value.name,
            sessions: count < 0 ? null : count,
            withdrawn: withdrawn[entry.key] == true,
          ),
        );
      }
    }

    final teacherNames = <String, String>{};
    Future<String> teacherName(String teacherId) async {
      final cached = teacherNames[teacherId];
      if (cached != null) return cached;
      final value =
          (await firestore.collection('users').doc(teacherId).get())
                  .data()?['name']
              as String? ??
          'Unassigned';
      teacherNames[teacherId] = value;
      return value;
    }

    final teachers = <_StudentTeacherHistoryItem>[];
    for (final entry in rosterClasses.entries) {
      for (final assignment
          in await classRosterRepository.teacherAssignmentsForClass(
            entry.key,
          )) {
        teachers.add(
          _StudentTeacherHistoryItem(
            className: entry.value.name,
            teacherName: await teacherName(assignment.teacherId),
            validFrom: assignment.interval.validFrom,
            validTo: assignment.interval.validTo,
            inferred: assignment.inferred,
          ),
        );
      }
    }
    teachers.sort((left, right) => right.validFrom.compareTo(left.validFrom));
    return _StudentHistory(sessions: sessions, teachers: teachers);
  }

  String _historyRange(DateTime validFrom, DateTime? validTo) {
    final format = DateFormat('d MMM yyyy, HH:mm');
    return '${format.format(validFrom)} – ${validTo == null ? 'Present' : format.format(validTo)}';
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: MediaQuery.of(context).size.width * 0.5,
        height: MediaQuery.of(context).size.height * 0.75,
        foregroundDecoration: dialogForegroundDecoration,
        child: Scaffold(
          backgroundColor: AxisColors.blackPurple50,
          body: Padding(
            padding: const EdgeInsetsGeometry.only(left: 40, right: 40),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 30),
                  SizedBox(
                    width: double.infinity,
                    child: Center(
                      child: Text(
                        'Student Information',
                        style: heading1,
                      ),
                    ),
                  ),
                  const SizedBox(height: 40),
                  const SizedBox(height: 40),
                  Text(
                    'Contact Details',
                    style: heading2,
                  ),
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 16,
                    runSpacing: 16,
                    children: [
                      _editableTextField('Name', 'name'),
                      _editableTextField('Email', 'email'),
                      _editableTextField(
                        'Contact Number',
                        'studentContactNo',
                      ),
                      _editableTextField("Parent's Name", 'parentName'),
                      _editableTextField(
                        "Parent's Contact Number",
                        'parentContactNo',
                      ),
                      _editableTextField('Address', 'address'),
                      _editableTextField('Postal Code', 'postalCode'),
                      _editableTextField('School', 'school'),
                      _editableTextField(
                        'Subject Combination',
                        'subjectCombi',
                      ),
                      SizedBox(
                        width: 310,
                        child: DropdownButtonFormField<StudentLevel>(
                          key: const Key('student-info-level'),
                          initialValue: selectedLevel,
                          decoration: const InputDecoration(
                            labelText: 'Student Level',
                          ),
                          items: [
                            for (final level in StudentLevel.values)
                              DropdownMenuItem(
                                value: level,
                                child: Text(level.label),
                              ),
                          ],
                          onChanged: (level) =>
                              setState(() => selectedLevel = level),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 40),
                  Text(
                    'Registered Classes',
                    style: heading2,
                  ),
                  const SizedBox(height: 20),
                  FutureBuilderTemplate(
                    future: _editorFuture,
                    builder: (context, snapshot) {
                      final editor = snapshot.data!;
                      final templateEntries =
                          editor.templateNames.entries.toList()..sort(
                            (left, right) => left.value.compareTo(right.value),
                          );
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_classDrafts.isEmpty)
                            Text(
                              'Not registered for any classes.',
                              style: body2,
                            )
                          else
                            Wrap(
                              spacing: 16,
                              runSpacing: 16,
                              children: [
                                for (final draft in _classDrafts.values)
                                  SizedBox(
                                    width: 480,
                                    child: Wrap(
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      spacing: 10,
                                      runSpacing: 8,
                                      children: [
                                        SizedBox(
                                          width: 210,
                                          child: DropdownButtonFormField<String>(
                                            key: ValueKey(
                                              '${draft.originalClassId}-${draft.templateId}',
                                            ),
                                            initialValue: draft.templateId,
                                            decoration: const InputDecoration(
                                              labelText: 'Subject',
                                            ),
                                            items: [
                                              for (final entry
                                                  in templateEntries)
                                                DropdownMenuItem(
                                                  value: entry.key,
                                                  child: Text(entry.value),
                                                ),
                                            ],
                                            onChanged: (templateId) {
                                              if (templateId == null) return;
                                              setState(() {
                                                draft.templateId = templateId;
                                                if (_resolvedClassId(
                                                      editor,
                                                      draft,
                                                    ) ==
                                                    null) {
                                                  draft.teacherId = null;
                                                }
                                              });
                                            },
                                          ),
                                        ),
                                        Text('taught by', style: body2),
                                        SizedBox(
                                          width: 190,
                                          child: DropdownButtonFormField<String>(
                                            key: ValueKey(
                                              '${draft.originalClassId}-${draft.templateId}-${draft.teacherId}',
                                            ),
                                            initialValue: draft.teacherId,
                                            decoration: const InputDecoration(
                                              labelText: 'Teacher',
                                            ),
                                            items: [
                                              for (final entry
                                                  in editor.staffNames.entries
                                                      .where(
                                                        (entry) =>
                                                            editor
                                                                .staff[entry
                                                                    .key]!
                                                                .classIds
                                                                .where(
                                                                  (classId) =>
                                                                      editor
                                                                          .classes[classId]
                                                                          ?.templateReference ==
                                                                      draft
                                                                          .templateId,
                                                                )
                                                                .length ==
                                                            1,
                                                      )
                                                      .toList()
                                                    ..sort(
                                                      (left, right) =>
                                                          left.value.compareTo(
                                                            right.value,
                                                          ),
                                                    ))
                                                DropdownMenuItem(
                                                  value: entry.key,
                                                  child: Text(entry.value),
                                                ),
                                            ],
                                            onChanged: (teacherId) => setState(
                                              () => draft.teacherId = teacherId,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          if (_hasChanges()) ...[
                            const SizedBox(height: 20),
                            AxisButton.text(
                              label: 'Save Changes',
                              width: 160,
                              height: 55,
                              isHighlighted: true,
                              onPressed: () => _saveChanges(editor),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 40),
                  FutureBuilderTemplate(
                    future: _historyFuture,
                    builder: (context, snapshot) {
                      final history = snapshot.data!;
                      if (history.sessions.isEmpty &&
                          history.teachers.isEmpty) {
                        return const SizedBox.shrink();
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (history.sessions.isNotEmpty) ...[
                            Text('Session Allocations', style: heading2),
                            const SizedBox(height: 20),
                            for (final item in history.sessions) ...[
                              Text(
                                '${item.className} · ${item.sessions == null ? 'Unallocated' : '${item.sessions} sessions'}',
                                style: heading3,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${item.termName}${item.withdrawn ? ' · Withdrawn' : ''}',
                                style: body2,
                              ),
                              const SizedBox(height: 12),
                            ],
                          ],
                          if (history.teachers.isNotEmpty) ...[
                            const SizedBox(height: 20),
                            Text('Teacher Allocation History', style: heading2),
                            const SizedBox(height: 20),
                            for (final item in history.teachers) ...[
                              Text(
                                '${item.className} taught by ${item.teacherName}',
                                style: heading3,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${_historyRange(item.validFrom, item.validTo)}${item.inferred ? ' · Migrated estimate' : ''}',
                                style: body2,
                              ),
                              const SizedBox(height: 12),
                            ],
                          ],
                        ],
                      );
                    },
                  ),
                  /* Text(
                    'Latest Invoice',
                    style: heading1,
                  ),
                  const SizedBox(height: 20),
                  /* invoiceWidget = InvoiceWidget(
                    id: 'INV-000013',
                    amt: 1140.00,
                    parentName: 'Goh Hui Hoon',
                    childName: 'Jaden kaiser',
                    address: '5 Kew Drive',
                    invoiceDateFormatted: '14 Jan 2026',
                    terms: 'Custom',
                    dueDateFormatted: '21 Jan 2026',
                    invoiceEntries: [
                      (
                        desc: 'HL Mathematics Lesson (Term 1)',
                        qty: 12,
                        rate: 95,
                        amt: 1140,
                      ),
                    ],
                    total: 1140,
                  ), */
                  const SizedBox(height: 20), */
                  const SizedBox(height: 30),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
