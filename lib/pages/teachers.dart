part of axis_dashboard;

class TeachersPage extends StatefulWidget {
  const TeachersPage({super.key});

  @override
  State<StatefulWidget> createState() => TeachersPageState();
}

class TeachersPageState extends State<TeachersPage> {
  bool hasLoaded = false;
  late List<TermData> termsData;
  late List<QueryDocumentSnapshot<JSON>> teachersData;
  final GenericCache<DocumentSnapshot<JSON>> classesCache = GenericCache(
    (classId) async => await firestore.collection('classes').doc(classId).get(),
  );
  late GlobalState globalState;
  late Map<String, List<ClassTeacherAssignment>> assignmentsByClass;

  late int currentTermIndex;

  Future<void> loadData() async {
    if (hasLoaded) return;
    globalState = GlobalState.fromJson(
      (await firestore.collection('global').doc('state').get()).data()!,
    );
    teachersData =
        (await (firestore
                    .collection('users')
                    .where(
                      'role',
                      whereIn: const ['teacher', 'admin'],
                    ))
                .get())
            .docs;
    await classesCache.initAll(collection: firestore.collection('classes'));
    assignmentsByClass = await classRosterRepository.assignmentsByClass();
    termsData = globalState.terms;
    currentTermIndex = monthKeyToTermIndex(
      globalState,
      DateTime.now().toTimestampStringShort(),
    );
    hasLoaded = true;
  }

  ({int month, int term, int allTime, int classes}) statsFor(
    QueryDocumentSnapshot<JSON> tDoc,
  ) {
    final teacherDataJson = tDoc.data();
    final classes = {
      for (final entry in classesCache.registry.entries)
        if (entry.value.data() != null)
          entry.key: ClassData.fromJson(entry.value.data()!),
    };
    final sessionKeysByClass = teacherSessionKeysByClass(
      teacherId: tDoc.id,
      currentClassIds: TeacherData.fromJson(teacherDataJson).classIds.toSet(),
      classes: classes,
      assignmentsByClass: assignmentsByClass,
    );
    final totals = teacherSessionTotals(
      sessionKeysByClass: sessionKeysByClass,
      classes: classes,
      globalState: globalState,
      termIndex: currentTermIndex,
      priorSessionCount:
          (teacherDataJson['priorSessionCount'] as num?)?.toInt() ?? 0,
    );
    return (
      month: totals.month,
      term: totals.term,
      allTime: totals.allTime,
      classes: TeacherData.fromJson(teacherDataJson).classIds.length,
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilderTemplate(
      future: () async {
        await loadData();
        return 1;
      }(),
      builder: (context, _) {
        final List<(String, int)> termEntries = [];
        for (int i = 0; i < termsData.length; i++) {
          termEntries.add((termsData[i].termName, i));
        }
        return Navbar(
          pageTitle: 'Teachers',
          actions: [
            AxisDropdownButton<int>(
              width: 140,
              entries: termEntries,
              initialSelection: currentTermIndex,
              onSelected: (newData) => setState(() {
                if (newData != null) currentTermIndex = newData;
              }),
            ),
          ],
          body: (context) => Center(
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const SizedBox(height: 40),
                    if (currentTermIndex >= termsData.length)
                      Text(
                        'No term reports to show for this term.',
                        style: body2,
                      ),
                    if (currentTermIndex < termsData.length)
                      for (final tDoc in teachersData) ...[
                        Builder(
                          key: ValueKey(
                            'teacher-card-${tDoc.id}-$currentTermIndex',
                          ),
                          builder: (context) {
                            final stats = statsFor(tDoc);
                            return AxisCard(
                              header: TeacherData.fromJson(tDoc.data()).name,
                              width: 600,
                              height: null,
                              child: Padding(
                                padding: const EdgeInsets.all(40),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Sessions this month: ${stats.month}',
                                      style: heading3,
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      'Sessions in ${termsData[currentTermIndex].termName}: ${stats.term}',
                                      style: heading3,
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      'Sessions all-time: ${stats.allTime}',
                                      style: heading3,
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      'No. of classes taught: ${stats.classes}',
                                      style: heading3,
                                    ),
                                    const SizedBox(height: 30),
                                    AxisButton.text(
                                      label: 'Show Term Report',
                                      onPressed: () async {
                                        await showDialog(
                                          context: context,
                                          builder: (_) => Center(
                                            child: SizedBox(
                                              width:
                                                  MediaQuery.of(
                                                    context,
                                                  ).size.width *
                                                  0.8,
                                              height:
                                                  MediaQuery.of(
                                                    context,
                                                  ).size.height *
                                                  0.8,
                                              child: Material(
                                                color: AxisColors.blackPurple50,
                                                child: TermReportWidget(
                                                  teacherId: tDoc.id,
                                                  termIndex: currentTermIndex,
                                                ),
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 30),
                      ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
