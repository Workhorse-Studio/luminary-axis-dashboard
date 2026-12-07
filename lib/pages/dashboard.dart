part of axis_dashboard;

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<StatefulWidget> createState() => DashboardPageState();
}

class DashboardPageState extends State<DashboardPage> {
  bool hasLoaded = false;
  String name = '';
  GlobalState? globalState;
  late TermData currentTerm;
  final GenericCache<DocumentSnapshot<JSON>> classesCache = GenericCache(
    (classId) async => firestore.collection('classes').doc(classId).get(),
  );
  final GenericCache<DocumentSnapshot<JSON>> teachersCache = GenericCache(
    (teacherId) async => firestore.collection('users').doc(teacherId).get(),
  );
  final GenericCache<DocumentSnapshot<JSON>> studentsCache = GenericCache(
    (studentId) async => firestore.collection('users').doc(studentId).get(),
  );
  final Set<String> pendingClassFilters = <String>{};
  final Set<StudentLevel> pendingLevelFilters = <StudentLevel>{};

  /// { studentId : { classId: teacherId } }
  final Map<String, Map<String, String?>> assignedTeachers = {};

  Future<String>? _adminLoad;
  Future<TermData>? _termLoad;
  Future<
    ({
      List<QueryDocumentSnapshot<JSON>> pending,
      List<QueryDocumentSnapshot<JSON>> templates,
    })
  >?
  _pendingLoad;

  /// This page's own updates (an onboarding, a filter, a saved teacher) read
  /// pending onboarding again, as they always have; rebuilds from outside
  /// (the navbar, the route) reuse what was read. A failed load is retried.
  @override
  void setState(VoidCallback fn) {
    _pendingLoad = null;
    _termLoad = null;
    super.setState(fn);
  }

  /// Hands the staff, classes and students just read to the Teachers and
  /// Teacher Details pages, which use them instead of reading them again.
  void _shareWithOtherPages() {
    try {
      _primeSharedCache();
    } catch (error) {
      debugPrint('Dashboard data not shared: $error');
    }
  }

  void _primeSharedCache() {
    dashboardCache.staff.prime(<String, JSON>{
      for (final entry in teachersCache.registry.entries)
        if (entry.value.data() case final JSON data) entry.key: data,
    });
    dashboardCache.classes.prime(<String, ClassData>{
      for (final entry in classesCache.registry.entries)
        if (entry.value.data() case final JSON data)
          entry.key: ClassData.fromJson(data),
    });
    dashboardCache.students.prime(<String, JSON>{
      for (final entry in studentsCache.registry.entries)
        if (entry.value.data() case final JSON data) entry.key: data,
    });
  }

  @override
  Widget build(BuildContext context) {
    return Navbar(
      pageTitle: 'Dashboard',
      body: (_) => Align(
        alignment: Alignment.topLeft,
        child: switch (role) {
          'teacher' => const TeacherSessionsView(),
          'admin' => FutureBuilderTemplate(
            // Kept across rebuilds: the navbar rebuilds this page as auth and
            // the route settle, and each new future read everything again.
            future: _adminLoad ??= () async {
              if (!hasLoaded) {
                try {
                  // Independent reads, so they run side by side. The profile
                  // was loaded on sign-in, so it is not read again. Each read
                  // that stalls is retried on a new connection.
                  final (profile, _, _, _) = await (
                    loadUser(),
                    firestoreRead(
                      () => classesCache.initAll(
                        collection: firestore.collection('classes'),
                        options: serverRead,
                      ),
                    ),
                    firestoreRead(
                      () => teachersCache.initAll(
                        query: firestore
                            .collection('users')
                            .where('role', whereIn: const ['teacher', 'admin']),
                        options: serverRead,
                      ),
                    ),
                    firestoreRead(
                      () => studentsCache.initAll(
                        query: firestore
                            .collection('users')
                            .where('role', isEqualTo: 'student'),
                        options: serverRead,
                      ),
                    ),
                  ).wait;
                  name = profile!['name'] as String;
                  hasLoaded = true;
                } catch (_) {
                  _adminLoad = null; // Retried on the next rebuild.
                  rethrow;
                }
                _shareWithOtherPages();
              }
              return name;
            }(),
            errorMsg: (_) => 'The dashboard could not be loaded.',
            onRetry: () => setState(() => _adminLoad = null),
            builder: (context, _) => Padding(
              padding: const EdgeInsets.only(left: 40, top: 40, right: 40),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.start,
                  children: [
                    Text(
                      'Welcome, $name!',
                      style: heading2,
                    ),
                    const SizedBox(height: 20),
                    Text(
                      "You're signed in as ${isAdmin ? 'an' : 'a'} ${isAdmin ? 'admin' : role}",
                      style: body2,
                    ),
                    const SizedBox(height: 30),
                    if (isAdmin)
                      FutureBuilderTemplate(
                        future: _termLoad ??= () async {
                          final gs = (globalState == null)
                              ? globalState = GlobalState.fromJson(
                                  (await firestoreRead(
                                    () => firestore
                                        .collection('global')
                                        .doc('state')
                                        .get(serverRead),
                                  )).data()!,
                                )
                              : globalState;

                          return currentTerm =
                              gs!.terms[gs.effectiveCurrentTermNum];
                        }(),
                        errorMsg: (_) =>
                            'The current term could not be loaded.',
                        // This page's setState reads the term again.
                        onRetry: () => setState(() {}),
                        builder: (context, snapshot) =>
                            // A term's first day is the day the previous
                            // one ended.
                            DateTime.now().isSameDayAs(currentTerm.startDay)
                            ? Text(
                                'New Term Setup Required\nPlease update initial session allocations for students before logging attendance for the new term.',
                                style: body2,
                              )
                            : const SizedBox(),
                      ),
                    const SizedBox(height: 30),
                    if (isAdmin) ...[
                      Text('Pending Onboarding', style: heading1),
                      const SizedBox(height: 10),
                      FutureBuilderTemplate(
                        future: _pendingLoad ??= () async {
                          final results = await Future.wait([
                            firestoreRead(
                              () => firestore
                                  .collection('global')
                                  .doc('state')
                                  .collection('pendingOnboarding')
                                  .get(serverRead),
                            ),
                            firestoreRead(
                              () => firestore
                                  .collection('templates')
                                  .get(serverRead),
                            ),
                          ]);
                          return (
                            pending: results[0].docs,
                            templates: results[1].docs,
                          );
                        }(),
                        errorMsg: (_) =>
                            'Pending onboarding could not be loaded.',
                        // This page's setState reads pending onboarding again.
                        onRetry: () => setState(() {}),
                        builder: (context, snapshot) {
                          final pending = snapshot.data!.pending;
                          final templates = snapshot.data!.templates;
                          final visibleCards = <Widget>[
                            for (final poDoc in pending)
                              ...generateSeparateOnboardingForEachClass(
                                poDoc,
                                450,
                              ),
                          ];
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AxisControlTheme(
                                child: Wrap(
                                  key: const Key(
                                    'pending-onboarding-filters',
                                  ),
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (final template in templates)
                                      FilterChip(
                                        key: ValueKey(
                                          'pending-class-filter-${template.id}',
                                        ),
                                        label: Text(
                                          ClassTemplate.fromJson(
                                            template.data(),
                                          ).className,
                                        ),
                                        selected: pendingClassFilters.contains(
                                          template.id,
                                        ),
                                        onSelected: (selected) => setState(() {
                                          selected
                                              ? pendingClassFilters.add(
                                                  template.id,
                                                )
                                              : pendingClassFilters.remove(
                                                  template.id,
                                                );
                                        }),
                                      ),
                                    for (final level in StudentLevel.values)
                                      FilterChip(
                                        key: ValueKey(
                                          'pending-level-filter-${level.name}',
                                        ),
                                        label: Text(level.label),
                                        selected: pendingLevelFilters.contains(
                                          level,
                                        ),
                                        onSelected: (selected) => setState(() {
                                          selected
                                              ? pendingLevelFilters.add(level)
                                              : pendingLevelFilters.remove(
                                                  level,
                                                );
                                        }),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 16),
                              if (pending.isEmpty)
                                Center(
                                  child: Text(
                                    'No students pending onboarding.',
                                    style: heading3,
                                  ),
                                )
                              else if (visibleCards.isEmpty)
                                Center(
                                  child: Text(
                                    'No pending students match these filters.',
                                    style: heading3,
                                  ),
                                )
                              else
                                LayoutBuilder(
                                  builder: (context, constraints) {
                                    const double minWidth = 450;
                                    const double spacing = 20;
                                    int crossAxisCount =
                                        (constraints.maxWidth + spacing) ~/
                                        (minWidth + spacing);
                                    if (crossAxisCount < 1) crossAxisCount = 1;
                                    final double itemWidth =
                                        (constraints.maxWidth -
                                            (crossAxisCount - 1) * spacing) /
                                        crossAxisCount;

                                    return Wrap(
                                      spacing: spacing,
                                      runSpacing: spacing,
                                      children: [
                                        for (final poDoc in pending)
                                          ...generateSeparateOnboardingForEachClass(
                                            poDoc,
                                            itemWidth,
                                          ),
                                      ],
                                    );
                                  },
                                ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 60),
                      Text('Classes', style: heading1),
                      const SizedBox(height: 10),

                      classesCache.registry.isEmpty
                          ? Center(
                              child: Text(
                                'No classes.',
                                style: heading3,
                              ),
                            )
                          : LayoutBuilder(
                              builder: (context, constraints) {
                                const double minWidth = 300;
                                const double spacing = 50;
                                int crossAxisCount =
                                    (constraints.maxWidth + spacing) ~/
                                    (minWidth + spacing);
                                if (crossAxisCount < 1) crossAxisCount = 1;
                                final double itemWidth =
                                    (constraints.maxWidth -
                                        (crossAxisCount - 1) * spacing) /
                                    crossAxisCount;

                                return Wrap(
                                  spacing: spacing,
                                  runSpacing: spacing,
                                  children: [
                                    for (final clEntry
                                        in classesCache.registry.entries)
                                      AxisCard(
                                        header: ClassData.fromJson(
                                          clEntry.value.data()!,
                                        ).name,
                                        width: itemWidth,
                                        height: 190,
                                        child: Padding(
                                          padding: const EdgeInsets.all(20),
                                          child: Column(
                                            children: [
                                              Row(
                                                children: [
                                                  Text(
                                                    'Teacher',
                                                    style: body2,
                                                  ),
                                                  const Spacer(),
                                                  Text(
                                                    TeacherData.fromJson(
                                                      teachersCache
                                                              .registry
                                                              .entries
                                                              .where(
                                                                (e) =>
                                                                    TeacherData.fromJson(
                                                                      e.value
                                                                          .data()!,
                                                                    ).classIds.contains(
                                                                      clEntry
                                                                          .key,
                                                                    ),
                                                              )
                                                              .firstOrNull
                                                              ?.value
                                                              .data() ??
                                                          TeacherData(
                                                            name: 'No teacher',
                                                            role: 'teacher',
                                                            classIds: [
                                                              clEntry.key,
                                                            ],
                                                            email: '',
                                                            offeredClassTemplates:
                                                                const [],
                                                            invoiceIds:
                                                                const {},
                                                          ).toJson(),
                                                    ).name,
                                                    style: body2,
                                                    textAlign: TextAlign.right,
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 8),
                                              Row(
                                                children: [
                                                  Text(
                                                    'Students',
                                                    style: body2,
                                                  ),
                                                  const Spacer(),
                                                  Text(
                                                    activeStudentCountForClass(
                                                      clEntry.key,
                                                    ).toString(),
                                                    style: body2,
                                                    textAlign: TextAlign.right,
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 8),
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                );
                              },
                            ),
                      const SizedBox(height: 30),
                      AxisButton.text(
                        label: 'Create New Class Template',
                        width: 260,
                        isHighlighted: true,
                        onPressed: () async {
                          final ClassTemplate? classData = await showDialog(
                            context: context,
                            builder: (_) => ClassCreationDialog(),
                          );
                          final String msg;
                          if (classData != null) {
                            await firestore
                                .collection('templates')
                                .add(classData.toJson());

                            msg = 'Class created successfully!';
                          } else {
                            msg = 'No new class created';
                          }
                          if (context.mounted) {
                            ScaffoldMessenger.of(
                              context,
                            ).showSnackBar(
                              SnackBar(
                                content: Text(msg),
                              ),
                            );
                          }
                          setState(() {});
                        },
                      ),
                      const SizedBox(height: 40),
                      const SizedBox(height: 60),
                      Text('Teachers', style: heading1),
                      const SizedBox(height: 10),

                      teachersCache.registry.isEmpty
                          ? Center(
                              child: Text(
                                'No teachers.',
                                style: heading3,
                              ),
                            )
                          : LayoutBuilder(
                              builder: (context, constraints) {
                                const double minWidth = 300;
                                const double spacing = 50;
                                int crossAxisCount =
                                    (constraints.maxWidth + spacing) ~/
                                    (minWidth + spacing);
                                if (crossAxisCount < 1) crossAxisCount = 1;
                                final double itemWidth =
                                    (constraints.maxWidth -
                                        (crossAxisCount - 1) * spacing) /
                                    crossAxisCount;

                                return Wrap(
                                  spacing: spacing,
                                  runSpacing: spacing,
                                  children: [
                                    for (final teacherEntry
                                        in teachersCache.registry.entries)
                                      Container(
                                        width: itemWidth,
                                        decoration: BoxDecoration(
                                          color: AxisColors.blackPurple30
                                              .withValues(alpha: 0.4),
                                          border: Border.all(
                                            color: AxisColors.blackPurple30,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.all(20),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Text(
                                                    TeacherData.fromJson(
                                                      teacherEntry.value
                                                          .data()!,
                                                    ).name,
                                                    style: heading2,
                                                  ),
                                                  const Spacer(),
                                                  AxisButton(
                                                    width: 45,
                                                    height: 45,
                                                    child: Icon(
                                                      Icons.edit,
                                                      color: AxisColors
                                                          .blackPurple20,
                                                    ),
                                                    onPressed: () async {
                                                      final TeacherData?
                                                      tData = await showDialog(
                                                        context: context,
                                                        builder: (_) =>
                                                            TeacherCreationDialog(
                                                              teacherId:
                                                                  teacherEntry
                                                                      .key,
                                                            ),
                                                      );
                                                      final String msg;
                                                      if (tData != null) {
                                                        final previousClassIds =
                                                            TeacherData.fromJson(
                                                              teacherEntry.value
                                                                  .data()!,
                                                            ).classIds.toSet();
                                                        await firestore
                                                            .collection(
                                                              'users',
                                                            )
                                                            .doc(
                                                              teacherEntry.key,
                                                            )
                                                            .set(
                                                              tData.toJson(),
                                                            );

                                                        for (final template
                                                            in tData
                                                                .offeredClassTemplates) {
                                                          bool exists = false;
                                                          for (final clId
                                                              in tData
                                                                  .classIds) {
                                                            final clDoc =
                                                                await classesCache
                                                                    .get(
                                                                      clId,
                                                                    );
                                                            if (!clDoc.exists)
                                                              continue;
                                                            if (ClassData.fromJson(
                                                                  clDoc.data()!,
                                                                ).templateReference ==
                                                                template) {
                                                              exists = true;
                                                              break;
                                                            }
                                                          }
                                                          if (!exists) {
                                                            final docRef = await firestore
                                                                .collection(
                                                                  'classes',
                                                                )
                                                                .add(
                                                                  ClassData(
                                                                    name: ClassTemplate.fromJson(
                                                                      (await (firestore
                                                                                  .collection(
                                                                                    'templates',
                                                                                  )
                                                                                  .doc(
                                                                                    template,
                                                                                  ))
                                                                              .get())
                                                                          .data()!,
                                                                    ).className,
                                                                    studentIds:
                                                                        const [],
                                                                    templateReference:
                                                                        template,
                                                                    attendance:
                                                                        {},
                                                                  ).toJson(),
                                                                );
                                                            classesCache
                                                                .registry[docRef
                                                                .id] = await docRef
                                                                .get();
                                                            await firestore
                                                                .collection(
                                                                  'users',
                                                                )
                                                                .doc(
                                                                  teacherEntry
                                                                      .key,
                                                                )
                                                                .update(
                                                                  {
                                                                    'classes':
                                                                        tData
                                                                            .classIds
                                                                          ..add(
                                                                            docRef.id,
                                                                          ),
                                                                  },
                                                                );
                                                          }
                                                        }
                                                        // Giving a class to this teacher
                                                        // moves it off whoever had it.
                                                        for (final releasedId
                                                            in await classRosterRepository
                                                                .releaseClassesFromOtherTeachers(
                                                                  teacherId:
                                                                      teacherEntry
                                                                          .key,
                                                                  classIds: tData
                                                                      .classIds
                                                                      .toSet()
                                                                      .difference(
                                                                        previousClassIds,
                                                                      ),
                                                                  recordedBy: auth
                                                                      .currentUser
                                                                      ?.uid,
                                                                )) {
                                                          await teachersCache
                                                              .get(
                                                                releasedId,
                                                                bypassCache:
                                                                    true,
                                                              );
                                                        }
                                                        await classRosterRepository
                                                            .syncTeacherAssignments(
                                                              teacherId:
                                                                  teacherEntry
                                                                      .key,
                                                              previousClassIds:
                                                                  previousClassIds,
                                                              nextClassIds:
                                                                  tData.classIds
                                                                      .toSet(),
                                                              recordedBy: auth
                                                                  .currentUser
                                                                  ?.uid,
                                                            );
                                                        teachersCache
                                                            .registry[teacherEntry
                                                            .key] = await firestore
                                                            .collection(
                                                              'users',
                                                            )
                                                            .doc(
                                                              teacherEntry.key,
                                                            )
                                                            .get();
                                                        msg =
                                                            'Teacher details updated!';
                                                        setState(() {});
                                                      } else {
                                                        msg =
                                                            'No updates made.';
                                                      }
                                                      if (context.mounted) {
                                                        ScaffoldMessenger.of(
                                                          context,
                                                        ).showSnackBar(
                                                          SnackBar(
                                                            content: Text(
                                                              msg,
                                                            ),
                                                          ),
                                                        );
                                                      }
                                                    },
                                                  ),
                                                ],
                                              ),

                                              FutureBuilderTemplate(
                                                future: () async {
                                                  final resolvedClasses =
                                                      <
                                                        ({
                                                          String id,
                                                          ClassData data,
                                                        })
                                                      >[];
                                                  for (final clId
                                                      in TeacherData.fromJson(
                                                        teacherEntry.value
                                                            .data()!,
                                                      ).classIds) {
                                                    final clDoc =
                                                        await classesCache.get(
                                                          clId,
                                                        );
                                                    if (!clDoc.exists) {
                                                      continue;
                                                    }
                                                    final data = clDoc.data();
                                                    if (data == null) {
                                                      continue;
                                                    }
                                                    resolvedClasses.add(
                                                      (
                                                        id: clId,
                                                        data:
                                                            ClassData.fromJson(
                                                              data,
                                                            ),
                                                      ),
                                                    );
                                                  }
                                                  return resolvedClasses;
                                                }(),
                                                builder: (context, snapshot) {
                                                  final resolvedClasses =
                                                      snapshot.data!;
                                                  if (resolvedClasses.isEmpty) {
                                                    return Text(
                                                      'No classes taught.',
                                                      style: body2,
                                                    );
                                                  }
                                                  return Column(
                                                    children: [
                                                      for (final classData
                                                          in resolvedClasses) ...[
                                                        const SizedBox(
                                                          height: 20,
                                                        ),
                                                        Container(
                                                          width:
                                                              double.infinity,
                                                          height: 40,
                                                          decoration: BoxDecoration(
                                                            borderRadius:
                                                                BorderRadius.circular(
                                                                  5,
                                                                ),
                                                            border: Border.all(
                                                              color: AxisColors
                                                                  .blackPurple30,
                                                            ),
                                                            color: AxisColors
                                                                .blackPurple30
                                                                .withValues(
                                                                  alpha: 0.6,
                                                                ),
                                                          ),
                                                          child: Padding(
                                                            padding:
                                                                const EdgeInsets.all(
                                                                  10,
                                                                ),
                                                            child: Row(
                                                              children: [
                                                                Text(
                                                                  classData
                                                                      .data
                                                                      .name,
                                                                  style: body2,
                                                                ),
                                                                const Spacer(),
                                                                Text(
                                                                  "${activeStudentCountForClass(classData.id)} students",
                                                                  style: body2.copyWith(
                                                                    color: body2
                                                                        .color!
                                                                        .withValues(
                                                                          alpha:
                                                                              0.2,
                                                                        ),
                                                                  ),
                                                                ),
                                                              ],
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ],
                                                  );
                                                },
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                );
                              },
                            ),
                      const SizedBox(height: 30),
                      AxisButton.text(
                        label: 'Add New Teacher',
                        width: 180,
                        isHighlighted: true,
                        onPressed: () async {
                          final TeacherData? tData = await showDialog(
                            context: context,
                            builder: (_) => TeacherCreationDialog(
                              teacherId: null,
                            ),
                          );
                          final String msg;
                          if (tData != null) {
                            String? clientCaseId;
                            String? serverCaseId;
                            try {
                              await runArmTrackedAction<void>(
                                feature: 'teacher_management',
                                operation: 'register_teacher',
                                severity: ArmSeverity.serious,
                                category: 'data_integrity',
                                captureScreenshot: true,
                                tags: <String, dynamic>{
                                  'teacherEmail': tData.email,
                                  'classTemplateCount':
                                      tData.offeredClassTemplates.length,
                                },
                                recoverySnapshotBuilder: () =>
                                    <String, dynamic>{
                                      'teacher': <String, dynamic>{
                                        'name': tData.name,
                                        'email': tData.email,
                                        'classIds': tData.classIds,
                                        'offeredClassTemplates':
                                            tData.offeredClassTemplates,
                                      },
                                    },
                                onReported: (result) {
                                  clientCaseId = result.caseId;
                                },
                                action: () async {
                                  final idToken = await auth.currentUser
                                      ?.getIdToken();
                                  if (idToken == null || idToken.isEmpty) {
                                    throw StateError(
                                      'A signed-in administrator is required to register a teacher.',
                                    );
                                  }
                                  final res = await makeRequest(
                                    body: jsonEncode({
                                      'op': 'registerTeacher',
                                      'name': tData.name,
                                      'email': tData.email,
                                    }).toJS,
                                    headers: <String, String>{
                                      'Content-Type': 'application/json',
                                      'Authorization': 'Bearer $idToken',
                                    },
                                  );
                                  serverCaseId = res.armCaseId;
                                  if (!res.ok) {
                                    throwArmResponseFailure(
                                      statusCode: res.statusCode,
                                      body: res.body,
                                      rawBody: res.rawBody,
                                      armCaseId: res.armCaseId,
                                    );
                                  }
                                  final body = res.body;
                                  if (body == null ||
                                      !body.containsKey('uid')) {
                                    throw body ??
                                        <String, Object?>{
                                          'statusCode': res.statusCode,
                                          if (res.rawBody.trim().isNotEmpty)
                                            'rawBody': res.rawBody,
                                        };
                                  }

                                  final String uid = body['uid'] as String;
                                  for (final template
                                      in tData.offeredClassTemplates) {
                                    bool exists = false;
                                    for (final clId in tData.classIds) {
                                      final clDoc = await classesCache.get(
                                        clId,
                                      );
                                      if (!clDoc.exists) continue;
                                      if (ClassData.fromJson(
                                            clDoc.data()!,
                                          ).templateReference ==
                                          template) {
                                        exists = true;
                                        break;
                                      }
                                    }
                                    if (!exists) {
                                      final docRef = await firestore
                                          .collection(
                                            'classes',
                                          )
                                          .add(
                                            ClassData(
                                              name: ClassTemplate.fromJson(
                                                (await (firestore
                                                            .collection(
                                                              'templates',
                                                            )
                                                            .doc(
                                                              template,
                                                            ))
                                                        .get())
                                                    .data()!,
                                              ).className,
                                              studentIds: const [],
                                              templateReference: template,
                                              attendance: {},
                                            ).toJson(),
                                          );
                                      classesCache.registry[docRef.id] =
                                          await docRef.get();
                                      await firestore
                                          .collection('users')
                                          .doc(
                                            uid,
                                          )
                                          .set(tData.toJson());
                                      await firestore
                                          .collection('users')
                                          .doc(
                                            uid,
                                          )
                                          .update(
                                            {
                                              'classes': tData.classIds
                                                ..add(
                                                  docRef.id,
                                                ),
                                            },
                                          );
                                    }
                                  }
                                  final docRef = firestore
                                      .collection('users')
                                      .doc(uid);
                                  await docRef.set(tData.toJson());
                                  for (final releasedId
                                      in await classRosterRepository
                                          .releaseClassesFromOtherTeachers(
                                            teacherId: uid,
                                            classIds: tData.classIds.toSet(),
                                            recordedBy: auth.currentUser?.uid,
                                          )) {
                                    await teachersCache.get(
                                      releasedId,
                                      bypassCache: true,
                                    );
                                  }
                                  await classRosterRepository
                                      .syncTeacherAssignments(
                                        teacherId: uid,
                                        previousClassIds: const <String>{},
                                        nextClassIds: tData.classIds.toSet(),
                                        recordedBy: auth.currentUser?.uid,
                                      );
                                  teachersCache.registry[docRef.id] =
                                      await docRef.get();
                                },
                              );
                              msg = 'New teacher added successfully!';
                              setState(() {});
                            } catch (_) {
                              showArmSnackBar(
                                context,
                                'Could not add teacher.',
                                caseId: serverCaseId ?? clientCaseId,
                              );
                              return;
                            }
                          } else {
                            msg = 'Action cancelled.';
                          }

                          if (context.mounted) {
                            ScaffoldMessenger.of(
                              context,
                            ).showSnackBar(
                              SnackBar(content: Text(msg)),
                            );
                          }
                        },
                      ),
                      const SizedBox(height: 40),
                    ],
                  ],
                ),
              ),
            ),
          ),
          String _ => const SizedBox(),
        },
      ),
    );
  }

  /// Students on the class roster who have not withdrawn from it.
  int activeStudentCountForClass(String classId) {
    final classDocument = classesCache.registry[classId];
    if (classDocument?.data() == null) return 0;
    final roster = ClassData.fromJson(
      classDocument!.data()!,
    ).studentIds.toSet();
    return roster.where((studentId) {
      final studentDocument = studentsCache.registry[studentId];
      if (studentDocument?.data() == null) return false;
      return StudentData.fromJson(
            studentDocument!.data()!,
          ).withdrawn[classId] !=
          true;
    }).length;
  }

  List<Widget> generateSeparateOnboardingForEachClass(
    QueryDocumentSnapshot<JSON> poDoc,
    double width,
  ) {
    final List<Widget> cards = [];
    final obd = OnboardingStudentData.fromJson(
      poDoc.data(),
    );
    for (final tempId in obd.classes) {
      if (!pendingOnboardingEntryMatchesFilters(
        student: obd,
        classTemplateId: tempId,
        classFilters: pendingClassFilters,
        levelFilters: pendingLevelFilters,
      )) {
        continue;
      }
      cards.add(
        AxisCard(
          // Keyed so a card never inherits the teacher picked on a card that
          // was approved and removed before it.
          key: ValueKey('pending-onboarding-${poDoc.id}-$tempId'),
          header: obd.studentName,
          width: width,
          height: null,
          child: Padding(
            padding: const EdgeInsets.only(
              left: 30,
              right: 30,
              bottom: 30,
            ),
            child: Align(
              alignment: Alignment.topLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(obd.level.label, style: heading3),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FutureBuilderTemplate(
                          future: (() async => ClassTemplate.fromJson(
                            (await firestore
                                    .collection('templates')
                                    .doc(tempId)
                                    .get())
                                .data()!,
                          ))(),
                          builder: (_, snapshot) => Text(
                            snapshot.data!.className,
                            style: heading3,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    "Contact: ${obd.studentContactNo}",
                    style: body2,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    "Parent: ${obd.parentName}",
                    style: body2,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    "Parent's Contact: ${obd.parentContactNo}",
                    style: body2,
                  ),
                  const SizedBox(height: 20),

                  Text(
                    "Assign a teacher:",
                    style: body2,
                  ),
                  const SizedBox(height: 8),
                  AxisDropdownButton(
                    width: 240,
                    entries: [
                      for (final tEntry in teachersCache.registry.entries.where(
                        (t) =>
                            TeacherData.fromJson(
                              t.value.data()!,
                            ).offeredClassTemplates.contains(
                              tempId,
                            ),
                      ))
                        (
                          TeacherData.fromJson(
                            tEntry.value.data()!,
                          ).name,
                          tEntry,
                        ),
                    ],
                    onSelected: (selection) {
                      if (!assignedTeachers.containsKey(poDoc.id)) {
                        assignedTeachers[poDoc.id] = {};
                      }
                      assignedTeachers[poDoc.id]![tempId] = selection?.key;
                    },
                  ),

                  const SizedBox(height: 20),
                  AxisButton.text(
                    label: 'Approve',
                    isHighlighted: true,
                    width: 100,
                    height: 60,
                    onPressed: () async {
                      final String msg;
                      if (assignedTeachers[poDoc.id]?[tempId] != null) {
                        String? clientCaseId;
                        try {
                          late final String nextMessage;
                          await runArmTrackedAction<void>(
                            feature: 'student_onboarding',
                            operation: 'approve_pending_onboarding',
                            severity: ArmSeverity.serious,
                            category: 'data_integrity',
                            captureScreenshot: true,
                            tags: <String, dynamic>{
                              'pendingOnboardingId': poDoc.id,
                              'classTemplateId': tempId,
                              'assignedTeacherId':
                                  assignedTeachers[poDoc.id]![tempId],
                            },
                            recoverySnapshotBuilder: () => <String, dynamic>{
                              'pendingOnboardingId': poDoc.id,
                              'studentName': obd.studentName,
                              'email': obd.email,
                              'remainingClasses': obd.classes,
                            },
                            onReported: (result) {
                              clientCaseId = result.caseId;
                            },
                            action: () async {
                              Future<void> clearPendingSubject() async {
                                obd.classes.remove(tempId);
                                final pending = firestore
                                    .collection('global')
                                    .doc('state')
                                    .collection('pendingOnboarding')
                                    .doc(poDoc.id);
                                if (obd.classes.isEmpty) {
                                  await pending.delete();
                                } else {
                                  await pending.update({
                                    'classes': obd.classes,
                                  });
                                }
                              }

                              final uid = await onboardStudent(obd);

                              final td = TeacherData.fromJson(
                                (await firestore
                                        .collection(
                                          'users',
                                        )
                                        .doc(
                                          assignedTeachers[poDoc.id]![tempId],
                                        )
                                        .get())
                                    .data()!,
                              );
                              // A repeated or duplicate request must not
                              // enrol the student in the subject twice, which
                              // bills them twice and leaves no teacher paid.
                              final student = StudentData.fromJson(
                                (await firestore
                                        .collection('users')
                                        .doc(uid)
                                        .get())
                                    .data()!,
                              );
                              String? enrolledClassId;
                              for (final classId
                                  in classesCache.registry.keys.toList()) {
                                final classJson = (await classesCache.get(
                                  classId,
                                  bypassCache: true,
                                )).data();
                                if (classJson == null) continue;
                                final enrolledClass = ClassData.fromJson(
                                  classJson,
                                );
                                if (enrolledClass.templateReference == tempId &&
                                    enrolledClass.studentIds.contains(uid) &&
                                    student.withdrawn[classId] != true) {
                                  enrolledClassId = classId;
                                  break;
                                }
                              }
                              if (enrolledClassId != null) {
                                if (td.classIds.contains(enrolledClassId)) {
                                  // Registering again would reset the
                                  // student's allocated sessions.
                                  await clearPendingSubject();
                                  nextMessage =
                                      '${obd.studentName} is already in this class, so the duplicate request was cleared.';
                                } else {
                                  nextMessage =
                                      '${obd.studentName} is already enrolled in this subject with another teacher. Withdraw them from that class in Term Details before moving them.';
                                }
                                return;
                              }

                              bool found = false;
                              for (final clId in td.classIds) {
                                final clRef = await classesCache.get(clId);
                                if (!clRef.exists) {
                                  continue;
                                }
                                final clData = clRef.data();
                                if (clData == null) {
                                  continue;
                                }
                                final cd = ClassData.fromJson(
                                  clData,
                                );
                                if (cd.templateReference == tempId) {
                                  await classRosterRepository.registerStudent(
                                    studentId: uid,
                                    classId: clId,
                                  );
                                  await classesCache.get(
                                    clId,
                                    bypassCache: true,
                                  );
                                  await studentsCache.get(
                                    uid,
                                    bypassCache: true,
                                  );

                                  found = true;
                                  break;
                                }
                              }
                              final template = ClassTemplate.fromJson(
                                (await firestore
                                        .collection('templates')
                                        .doc(tempId)
                                        .get())
                                    .data()!,
                              );
                              if (!found) {
                                nextMessage =
                                    'The selected teacher does not teach any ${template.className} classes.';
                                return;
                              }

                              await clearPendingSubject();
                              nextMessage = 'Student has been onboarded';
                            },
                          );
                          msg = nextMessage;
                          setState(() {});
                        } catch (_) {
                          showArmSnackBar(
                            context,
                            'Failed to approve onboarding submission.',
                            caseId: clientCaseId,
                          );
                          return;
                        }
                      } else {
                        msg =
                            "Please select a teacher to assign to this student.";
                      }

                      if (context.mounted) {
                        ScaffoldMessenger.of(
                          context,
                        ).showSnackBar(
                          SnackBar(
                            content: Text(
                              msg,
                            ),
                          ),
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 14),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return cards;
  }
}

bool pendingOnboardingEntryMatchesFilters({
  required OnboardingStudentData student,
  required String classTemplateId,
  required Set<String> classFilters,
  required Set<StudentLevel> levelFilters,
}) =>
    (classFilters.isEmpty || classFilters.contains(classTemplateId)) &&
    (levelFilters.isEmpty || levelFilters.contains(student.level));
