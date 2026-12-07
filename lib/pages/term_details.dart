part of axis_dashboard;

class TermDetailsPage extends StatefulWidget {
  const TermDetailsPage({super.key});

  @override
  State<StatefulWidget> createState() => TermDetailsPageState();
}

typedef ClassAllocations = Map<String, int>;

class TermDetailsPageState extends State<TermDetailsPage> {
  int currentTabIndex = 0;
  GlobalState? globalState;
  Future<GlobalState?>? _initialLoad;
  bool sortASC = false, sortRSC = false;
  final CollectionReference<JSON> allocsColl = firestore
      .collection('global')
      .doc('state')
      .collection('allocations');
  final Map<String, TextEditingController> controllers = {};
  final Map<String, String> classIdToTeacherNameMap = {};
  final TextEditingController searchController = TextEditingController();
  final TextEditingController filterClassMenuController = TextEditingController(
        text: 'None',
      ),
      filterISCMenuController = TextEditingController(),
      filterFSCMenuController = TextEditingController(),
      allocateAllSessionsController = TextEditingController();
  Timer? _searchTimer;
  String _searchQuery = '';
  Set<StudentLevel?> _selectedLevels = <StudentLevel?>{};

  final TextEditingController termNameController = TextEditingController();

  final GenericCache<DocumentSnapshot<JSON>> classesCache = GenericCache(
    (classId) async =>
        (await firestore.collection('classes').doc(classId).get()),
  );
  final GenericCache<DocumentSnapshot<JSON>> studentsCache = GenericCache(
    (studentId) async =>
        (await firestore.collection('users').doc(studentId).get()),
  );
  final GenericCache<DocumentSnapshot<JSON>> allocationsCache = GenericCache(
    (id) async => (await firestore
        .collection('global')
        .doc('state')
        .collection('allocations')
        .doc(id)
        .get()),
  );

  /// Student rows in the current view, keyed by student and class. Every term
  /// tab renders the same rows, so keying them stops each tab adding a copy.
  final Map<String, (DocumentSnapshot<JSON>, String)> _visibleRowsByKey = {};
  int _visibleRowsGeneration = 0;
  Iterable<(DocumentSnapshot<JSON>, String)> get visibleRows =>
      _visibleRowsByKey.values;
  List<Widget> tabViews = [];

  @override
  void dispose() {
    _searchTimer?.cancel();
    searchController.dispose();
    filterClassMenuController.dispose();
    filterISCMenuController.dispose();
    filterFSCMenuController.dispose();
    allocateAllSessionsController.dispose();
    termNameController.dispose();
    for (final controller in controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _visibleRowsByKey.clear();
    _visibleRowsGeneration++;

    return FutureBuilderTemplate(
      // Kept across rebuilds. A rebuild while loading made a new future that
      // returned at once (the term was read first), so the page drew empty
      // tables until the first load finished.
      future: _initialLoad ??=
          () async {
            if (globalState != null) return globalState;
            globalState ??= GlobalState.fromJson(
              (await firestore.collection('global').doc('state').get()).data()!,
            );
            // Open on the term running today rather than the oldest term.
            currentTabIndex = monthKeyToTermIndex(
              globalState!,
              DateTime.now().toTimestampStringShort(),
            ).clamp(0, globalState!.terms.length - 1);
            await Future.wait([
              allocationsCache.initAll(collection: allocsColl),
              classesCache.initAll(collection: firestore.collection('classes')),
              studentsCache.initAll(
                query: firestore
                    .collection('users')
                    .where('role', isEqualTo: 'student'),
              ),
            ]);
            termNameController.text =
                globalState!.terms[currentTabIndex].termName;
            setState(() {});
            return globalState;
          }().catchError((Object error) {
            // Retried on the next rebuild, as before.
            _initialLoad = null;
            globalState = null;
            throw error;
          }),

      builder: (context, snapshot) => Navbar(
        pageTitle: 'Term Details',
        actions: [
          Row(
            key: ValueKey(currentTabIndex),
            children: [
              RichText(
                text: TextSpan(
                  text: DateTime.fromMillisecondsSinceEpoch(
                    globalState!.terms[currentTabIndex].termStartDate,
                  ).toTimestampStringShort(),
                  style: body2.copyWith(fontWeight: FontWeight.bold),
                  children: [
                    TextSpan(
                      text: ' to ',
                      style: body2,
                      children: [
                        TextSpan(
                          text: DateTime.fromMillisecondsSinceEpoch(
                            globalState!.terms[currentTabIndex].termEndDate,
                          ).toTimestampStringShort(),
                          style: body2.copyWith(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              AxisButton.text(
                label: 'Modify End Date',
                onPressed: () async {
                  final endDate = await showDatePicker(
                    context: context,
                    initialDate: DateTime.fromMillisecondsSinceEpoch(
                      globalState!.terms[currentTabIndex].termEndDate,
                    ),
                    firstDate: DateTime.now().subtract(
                      const Duration(days: 30 * 6),
                    ),
                    lastDate: DateTime.now().add(const Duration(days: 30 * 6)),
                    builder: (context, child) {
                      return Theme(
                        data: Theme.of(context).copyWith(
                          colorScheme: const ColorScheme.dark(
                            primary: AxisColors.lilacPurple50,
                            onPrimary: AxisColors.white50,
                            surface: AxisColors.blackPurple30,
                            onSurface: AxisColors.white50,
                          ),
                          dialogBackgroundColor: AxisColors.blackPurple50,
                          textButtonTheme: TextButtonThemeData(
                            style: TextButton.styleFrom(
                              foregroundColor: AxisColors.lilacPurple20,
                            ),
                          ),
                          dialogTheme: DialogThemeData(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                              side: const BorderSide(
                                color: AxisColors.blackPurple20,
                              ),
                            ),
                          ),
                        ),
                        child: child!,
                      );
                    },
                  );
                  if (endDate == null) return;

                  final bool? confirm = await showDialog(
                    context: context,
                    builder: (_) => ConfirmationDialog(
                      confirmationMsg:
                          'End ${globalState!.terms[currentTabIndex].termName} at 00:00 on ${DateFormat('d MMM yyyy').format(endDate)}? Sessions on that day will belong to the next term, and all later term dates will shift to match.',
                    ),
                  );
                  if (confirm == null || !confirm) return;
                  final List<TermData> newData = rebuildTermsAfterEndDateChange(
                    terms: globalState!.terms,
                    currentTabIndex: currentTabIndex,
                    newEndDateMillis: endDate.millisecondsSinceEpoch,
                  );
                  await firestore.collection('global').doc('state').update({
                    'terms': newData.map((e) => e.toJson()),
                  });
                  if (context.mounted) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Term end date set successfully!',
                          style: body2,
                        ),
                      ),
                    );
                    globalState = GlobalState.fromJson(
                      (await firestore.collection('global').doc('state').get())
                          .data()!,
                    );
                  }

                  setState(() {});
                },
              ),
            ],
          ),

          const SizedBox(width: 60),
          SizedBox(
            width: 240,
            height: 50,
            child: TextField(
              controller: termNameController,
              onSubmitted: (newTermName) async {
                final oldTerm = globalState!.terms[currentTabIndex];
                final newTerm = TermData(
                  termEndDate: oldTerm.termEndDate,
                  termName: newTermName,
                  termStartDate: oldTerm.termStartDate,
                );
                final tmp = globalState!.terms;
                tmp[currentTabIndex] = newTerm;

                await firestore.collection('global').doc('state').update({
                  'terms': tmp.map((t) => t.toJson()),
                });
                globalState = GlobalState.fromJson(
                  (await firestore.collection('global').doc('state').get())
                      .data()!,
                );

                final oldTermDoc = await allocationsCache.get(oldTerm.termName);
                allocationsCache.registry[newTermName] = oldTermDoc;
                await allocsColl
                    .doc(newTermName)
                    .set(
                      (!oldTermDoc.exists || oldTermDoc.data() == null)
                          ? {}
                          : oldTermDoc.data()!,
                    );
                allocationsCache.registry.remove(oldTerm.termName);

                setState(() {});
              },
              style: body2,
              decoration: InputDecoration(
                hint: Text(
                  termNameController.text,
                  style: body2.copyWith(
                    color: AxisColors.blackPurple20.withValues(alpha: 0.5),
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: AxisColors.lilacPurple20),
                ),
                enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(
                    color: AxisColors.lilacPurple50.withValues(alpha: 0.7),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 20),
          AxisButton.text(
            label: 'Create New Term',
            onPressed: () async {
              final lastTerm = globalState!.terms.last;
              // The new term starts on the day the last one ends.
              final termStartDate = lastTerm.termEndDate;
              final termEndDate =
                  termStartDate + const Duration(days: 30 * 3).inMilliseconds;
              final termName = await showDialog<String>(
                context: context,
                builder: (_) => NewTermDialog(
                  existingNames: {
                    for (final term in globalState!.terms) term.termName,
                  },
                  suggestedName: suggestNextTermName(globalState!.terms),
                  startDate: DateTime.fromMillisecondsSinceEpoch(termStartDate),
                  endDate: DateTime.fromMillisecondsSinceEpoch(termEndDate),
                ),
              );
              if (termName == null) return;
              final allocs = {
                for (final cl in classesCache.registry.entries)
                  cl.key: {
                    for (final studentId in ClassData.fromJson(
                      cl.value.data()!,
                    ).studentIds)
                      if (StudentData.fromJson(
                            (await studentsCache.get(studentId)).data()!,
                          ).withdrawn[cl.key] !=
                          true)
                        studentId: -1,
                  },
              };

              await allocsColl.doc(termName).set(allocs);

              await firestore.collection('global').doc('state').update({
                'terms': [
                  ...globalState!.terms.map((t) => t.toJson()),
                  TermData(
                    termEndDate: termEndDate,
                    termName: termName,
                    termStartDate: termStartDate,
                  ).toJson(),
                ],
              });
              globalState = GlobalState.fromJson(
                (await firestore.collection('global').doc('state').get())
                    .data()!,
              );
              final batch = firestore.batch();
              for (final studentEntry in studentsCache.registry.entries) {
                batch.update(
                  firestore.collection('users').doc(studentEntry.key),
                  {
                    'invoiceIds': [
                      ...StudentData.fromJson(
                        studentEntry.value.data()!,
                      ).invoiceIds,
                      null,
                    ],
                  },
                );
              }
              await batch.commit();
              await studentsCache.initAll(
                query: firestore
                    .collection('users')
                    .where('role', isEqualTo: 'student'),
                force: true,
              );
              await studentAttendanceStore.run(
                classesCache: classesCache,
                studentCache: studentsCache,
                globalState: globalState!,
              );
              setState(() {});
            },
          ),
        ],
        body: (context) => DefaultTabController(
          length: globalState == null ? 0 : globalState!.terms.length,
          initialIndex: currentTabIndex,
          child: SizedBox(
            width: MediaQuery.of(context).size.width,
            height: MediaQuery.of(context).size.height,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.start,
              children: [
                Container(
                  width: MediaQuery.of(context).size.width,
                  height: 60,
                  child: Padding(
                    padding: const EdgeInsetsGeometry.only(left: 40, right: 40),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 360,
                          height: 44,
                          child: TextField(
                            key: const ValueKey('term-student-search'),
                            controller: searchController,
                            onChanged: _scheduleSearch,
                            onSubmitted: _applySearch,
                            style: body2,
                            textInputAction: TextInputAction.search,
                            decoration: axisInputDecoration(
                              hintText: 'Filter students',
                              prefixIcon: const Icon(Icons.search, size: 20),
                              suffixIcon: _searchQuery.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: 'Clear student filter',
                                      onPressed: () {
                                        searchController.clear();
                                        _applySearch('');
                                      },
                                      icon: const Icon(Icons.close, size: 20),
                                    ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 30),
                        createFilterMenu(
                          context,
                          controller: filterClassMenuController,
                          entries: [
                            for (final classEntry
                                in classesCache.registry.entries)
                              DropdownMenuEntry(
                                label: ClassData.fromJson(
                                  classEntry.value.data()!,
                                ).name,
                                value: classEntry.value,
                                style: menuEntryStyle,
                              ),
                          ],
                        ),
                        const SizedBox(width: 20),
                        LevelFilterMenu(
                          selected: _selectedLevels,
                          onChanged: (levels) =>
                              setState(() => _selectedLevels = levels),
                        ),
                        const Spacer(),
                        SizedBox(
                          width: 230,
                          child: TextField(
                            controller: allocateAllSessionsController,
                            decoration: InputDecoration(
                              hint: Text(
                                'Allocate sessions for all',
                                style: body2.copyWith(
                                  color: AxisColors.blackPurple20.withValues(
                                    alpha: 0.5,
                                  ),
                                ),
                              ),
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
                        ),
                        const SizedBox(width: 20),
                        AxisButton.text(
                          label: 'Allocate',
                          isHighlighted: true,
                          onPressed: () async {
                            String msg;
                            if (int.tryParse(
                                  allocateAllSessionsController.text.trim(),
                                ) !=
                                null) {
                              msg = 'Allocated all sessions successfully!';
                              final int sc = int.parse(
                                allocateAllSessionsController.text.trim(),
                              );
                              final targets = visibleRows.toList();
                              final res = await showDialog<bool>(
                                context: context,
                                builder: (_) => ConfirmationDialog(
                                  confirmationMsg:
                                      "This action will allocate $sc sessions for every student visible in the current view (${targets.length} students). Are you sure you want to continue?",
                                ),
                              );
                              final allocDoc = await allocationsCache.get(
                                globalState!.terms[currentTabIndex].termName,
                              );
                              final allocData =
                                  (!allocDoc.exists || allocDoc.data() == null)
                                  ? TermAllocation(sessions: {})
                                  : TermAllocation.fromJson(allocDoc.data()!);
                              if (res == true) {
                                for (final row in targets) {
                                  final studentId = row.$1.id;
                                  final classId = row.$2;
                                  if (!allocData.sessions.containsKey(
                                    classId,
                                  )) {
                                    allocData.sessions[classId] = {};
                                  }
                                  allocData.sessions[classId]![studentId] = sc;
                                }

                                await allocsColl
                                    .doc(
                                      globalState!
                                          .terms[currentTabIndex]
                                          .termName,
                                    )
                                    .set(allocData.toJson());
                                allocationsCache.registry[globalState!
                                    .terms[currentTabIndex]
                                    .termName] = await allocsColl
                                    .doc(
                                      globalState!
                                          .terms[currentTabIndex]
                                          .termName,
                                    )
                                    .get();

                                if (context.mounted) {
                                  ScaffoldMessenger.of(
                                    context,
                                  ).showSnackBar(
                                    SnackBar(content: Text(msg)),
                                  );
                                }
                                if (mounted) setState(() {});
                              } else {
                                msg = 'Action cancelled.';
                              }
                            } else {
                              msg = 'Error: Invalid input provided.';
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                TabBar(
                  isScrollable: true,
                  key: ValueKey(
                    globalState!.terms.map((t) => t.termName).join('-'),
                  ),
                  onTap: (index) {
                    currentTabIndex = index;
                    termNameController.text =
                        globalState!.terms[index].termName;
                    setState(() {});
                  },
                  dividerColor: AxisColors.blackPurple20.withValues(
                    alpha: 0.35,
                  ),
                  indicatorColor: AxisColors.lilacPurple20,

                  tabs: [
                    for (final term in globalState!.terms)
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          term.termName,
                          style: body2.copyWith(
                            color:
                                globalState!.terms[currentTabIndex].termName ==
                                    term.termName
                                ? AxisColors.lilacPurple20
                                : AxisColors.lilacPurple50,
                          ),
                        ),
                      ),
                  ],
                ),
                // Fills the space left under the search row and term tabs
                // (a fixed height here overflowed the page by a few px).
                Expanded(
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: FutureBuilderTemplate(
                      future: () async {
                        final doc = await allocationsCache.get(
                          globalState!.terms[currentTabIndex].termName,
                        );
                        if (!doc.exists || doc.data() == null) {
                          return TermAllocation(sessions: {});
                        }
                        return TermAllocation.fromJson(doc.data()!);
                      }(),
                      builder: (context, snapshot) => TabBarView(
                        key: ValueKey(
                          '${filterClassMenuController.text}-$_searchQuery-${termLevelFilterLabel(_selectedLevels)}-${snapshot.data!.sessions}',
                        ),
                        children: rebuildTabViews(snapshot.data!),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> rebuildTabViews(TermAllocation allocData) {
    tabViews.clear();
    for (int i = 0; i < globalState!.terms.length; i++) {
      tabViews.add(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.start,
          children: [
            Expanded(
              child: FutureBuilderTemplate(
                future: () async {
                  final generation = _visibleRowsGeneration;
                  final List<DataRow> rows = [];
                  // Remaining sessions include unused sessions carried over
                  // from earlier terms, which are never billed again.
                  final allocationsByTerm = {
                    ...await loadTermAllocations(),
                    globalState!.terms[currentTabIndex].termName: allocData,
                  };
                  for (final entry in classesCache.registry.entries) {
                    final cd = (await classesCache.get(
                      entry.key,
                    ));
                    final classData = ClassData.fromJson(
                      cd.data()!,
                    );
                    final termBalances = sessionBalancesByTerm(
                      classId: cd.id,
                      classData: classData,
                      globalState: globalState!,
                      allocationsByTerm: allocationsByTerm,
                    )[currentTabIndex];
                    if (filterClassMenuController.text != 'None' &&
                        filterClassMenuController.text != classData.name) {
                      continue;
                    }
                    rows.add(
                      DataRow(
                        color: WidgetStatePropertyAll(
                          AxisColors.blackPurple20.withValues(
                            alpha: 0.14,
                          ),
                        ),
                        cells: [
                          DataCell(
                            RichText(
                              text: TextSpan(
                                text: classData.name,
                                style: heading3,
                                children: [
                                  TextSpan(
                                    style: body2,
                                    text:
                                        "     by ${!classIdToTeacherNameMap.containsKey(entry.key) ? classIdToTeacherNameMap[entry.key] = TeacherData.fromJson(
                                                (await firestore.collection(
                                                  'users',
                                                ).where(
                                                  'role',
                                                  whereIn: const [
                                                    'teacher',
                                                    'admin',
                                                  ],
                                                ).where(
                                                  'classes',
                                                  arrayContains: entry.key,
                                                ).get()).docs.first.data(),
                                              ).name : classIdToTeacherNameMap[entry.key]}",
                                  ),
                                ],
                              ),
                            ),
                          ),
                          DataCell.empty,
                          DataCell.empty,
                          DataCell.empty,
                        ],
                      ),
                    );

                    /* int startIndex = 1;
                                        int numEntriesAdded = 0; */
                    final studentIds = {
                      ...classData.studentIds,
                      ...?allocData.sessions[cd.id]?.keys,
                    };
                    for (final stId in studentIds) {
                      final sd = (await studentsCache.get(
                        stId,
                      ));
                      if (!sd.exists || sd.data() == null) {
                        continue;
                      }
                      final studentData = StudentData.fromJson(
                        sd.data()!,
                      );
                      if (!invoiceNameMatchesSearch(
                        studentData.name,
                        _searchQuery,
                      )) {
                        continue;
                      }
                      if (studentData.withdrawn[cd.id] == true) continue;
                      if (!studentBelongsToTerm(
                        student: studentData,
                        term: globalState!.terms[currentTabIndex],
                        hasAllocation:
                            allocData.sessions[cd.id]?.containsKey(sd.id) ??
                            false,
                      )) {
                        continue;
                      }
                      if (!termLevelFilterMatches(
                        studentData.level,
                        _selectedLevels,
                      )) {
                        continue;
                      }
                      // A build that has since been replaced must not add
                      // rows for a view that is no longer shown.
                      if (generation == _visibleRowsGeneration) {
                        _visibleRowsByKey['${sd.id}|${cd.id}'] = (sd, cd.id);
                      }

                      final int? sessionCount =
                          allocData.sessions[cd.id]?[sd.id];
                      final String rowData =
                          sessionCount == null || sessionCount == -1
                          ? 'Unallocated'
                          : "$sessionCount";
                      final rowKey = "${entry.key}-$stId-$rowData";

                      if (!controllers.containsKey(rowKey)) {
                        controllers[rowKey] = TextEditingController(
                          text: rowData,
                        );
                      }
                      final r = DataRow(
                        color: rowData != 'Unallocated'
                            ? null
                            : WidgetStatePropertyAll(
                                Colors.yellow.withValues(
                                  alpha: 0.1,
                                ),
                              ),
                        cells: [
                          DataCell(
                            Text(
                              studentData.name,
                              style: body2,
                            ),
                            onTap: () async {
                              final sd = await studentsCache.get(stId);
                              if (!context.mounted) return;
                              final saved = await showDialog<bool>(
                                context: context,
                                builder: (_) => StudentInfoDialog(
                                  studentId: stId,
                                  studentData: sd,
                                  classIdToTeacherNameMap:
                                      classIdToTeacherNameMap,
                                ),
                              );
                              if (saved != true) return;
                              // A move changes rosters and allocations, so
                              // reload them before redrawing the table.
                              await studentsCache.get(stId, bypassCache: true);
                              await classesCache.initAll(
                                collection: firestore.collection('classes'),
                                force: true,
                              );
                              await allocationsCache.get(
                                globalState!.terms[currentTabIndex].termName,
                                bypassCache: true,
                              );
                              if (mounted) setState(() {});
                            },
                          ),
                          DataCell(
                            TextField(
                              controller: controllers[rowKey]!,
                              onEditingComplete: () async {
                                final String msg;

                                final int? newInt = int.tryParse(
                                  controllers[rowKey]!.text,
                                );
                                if (controllers[rowKey]!.text.isEmpty) {
                                  msg = 'Action cancelled.';
                                  controllers[rowKey]!.text = rowData;
                                } else if (newInt != null && newInt >= 0) {
                                  // Merged rather than updated, so a term
                                  // without an allocation document yet is
                                  // created instead of failing silently.
                                  await allocsColl
                                      .doc(
                                        globalState!
                                            .terms[currentTabIndex]
                                            .termName,
                                      )
                                      .set(<String, Object?>{
                                        cd.id: <String, Object?>{sd.id: newInt},
                                      }, SetOptions(merge: true));
                                  await allocationsCache.get(
                                    globalState!
                                        .terms[currentTabIndex]
                                        .termName,
                                    bypassCache: true,
                                  );

                                  msg = 'Updated session count successfully!';

                                  setState(() {});
                                } else {
                                  msg =
                                      'Enter a whole number of sessions (0 or more).';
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
                              },
                              decoration: InputDecoration(
                                hint: Text(
                                  controllers[rowKey]!.value.text,
                                  style: body2.copyWith(
                                    color: AxisColors.blackPurple20,
                                  ),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderSide: BorderSide(
                                    color: AxisColors.lilacPurple20.withValues(
                                      alpha: 0.6,
                                    ),
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderSide: BorderSide(
                                    color: AxisColors.lilacPurple50.withValues(
                                      alpha: 0.4,
                                    ),
                                  ),
                                ),
                              ),
                              style: body2,
                            ),
                          ),
                          DataCell(
                            _RemainingSessionsLabel(
                              balance:
                                  termBalances[stId] ?? SessionBalance.empty,
                              unallocated: rowData == 'Unallocated',
                            ),
                          ),
                          DataCell(
                            AxisNMButton(
                              label: 'Withdraw',
                              onPressed: () async {
                                final DateTime? effectiveAt = await showDialog(
                                  context: context,
                                  builder: (_) => WithdrawalConfirmationDialog(
                                    className: classData.name,
                                  ),
                                );
                                String msg;
                                if (effectiveAt != null) {
                                  try {
                                    await withdrawStudentFromClass(
                                      studentId: stId,
                                      classId: (await classesCache.get(
                                        entry.key,
                                      )).id,
                                      effectiveAt: effectiveAt,
                                    );
                                    await classesCache.get(
                                      entry.key,
                                      bypassCache: true,
                                    );
                                    await studentsCache.get(
                                      stId,
                                      bypassCache: true,
                                    );
                                    msg =
                                        'Withdrawn student from class successfully!';
                                  } catch (error) {
                                    msg = withdrawalFailureMessage(error);
                                  }
                                } else {
                                  msg = 'Action cancelled';
                                }
                                if (mounted) {
                                  ScaffoldMessenger.of(
                                    context,
                                  ).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        msg,
                                        style: body2,
                                      ),
                                    ),
                                  );
                                }
                                if (mounted) setState(() {});
                              },
                            ),
                          ),
                        ],
                      );
                      rows.add(r);
                    }
                    if (rows.last.cells[1] == DataCell.empty) {
                      rows.removeLast();
                    } /* else {
                                          rows.replaceRange(
                                            startIndex,
                                            startIndex + numEntriesAdded,
                                            rows.sublist(
                                              startIndex,
                                              startIndex + numEntriesAdded + 1,
                                            ).,
                                          );

                                          startIndex = rows.length - 1;
                                        } */
                  }
                  return rows;
                }(),
                builder: (context, snapshot) => DataTable2(
                  dividerThickness: 0.2,
                  border: TableBorder(
                    verticalInside: BorderSide(
                      color: AxisColors.blackPurple20.withValues(alpha: 0.35),
                      width: 1,
                    ),
                    horizontalInside: BorderSide(
                      color: AxisColors.blackPurple20.withValues(alpha: 0.15),
                      width: 0.5,
                    ),
                  ),
                  dataRowHeight: 80,
                  columns: [
                    DataColumn2(
                      fixedWidth: 280,
                      label: Text(
                        'Name',
                        style: body2.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    DataColumn2(
                      onSort: (columnIndex, ascending) {
                        setState(() {
                          sortASC = ascending;
                        });
                      },
                      label: Text(
                        'Allocated Session Count',
                        style: body2.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    DataColumn2(
                      onSort: (columnIndex, ascending) {
                        setState(() {
                          sortRSC = ascending;
                        });
                      },
                      label: Text(
                        'Remaining Session Count',
                        style: body2.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const DataColumn2(
                      label: SizedBox(),
                    ),
                  ],
                  rows: snapshot.data ?? const [],
                ),
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      );
    }
    return tabViews;
  }

  void _scheduleSearch(String query) {
    _searchTimer?.cancel();
    _searchTimer = Timer(
      const Duration(milliseconds: 160),
      () => _applySearch(query),
    );
  }

  void _applySearch(String query) {
    _searchTimer?.cancel();
    final normalizedQuery = query.trim();
    if (!mounted || normalizedQuery == _searchQuery) return;
    setState(() => _searchQuery = normalizedQuery);
  }

  Widget createFilterMenu<T>(
    BuildContext context, {
    required TextEditingController controller,
    required List<DropdownMenuEntry<T>> entries,
  }) => DropdownMenu(
    leadingIcon: controller.value.text != 'None' ? Icon(Icons.check) : null,
    controller: controller,
    inputDecorationTheme: InputDecorationTheme(
      enabledBorder: OutlineInputBorder(
        borderSide: BorderSide(
          color: AxisColors.blackPurple30.withValues(alpha: 0.8),
        ),
      ),
      border: OutlineInputBorder(
        borderSide: BorderSide(
          color: AxisColors.blackPurple30.withValues(alpha: 0.8),
        ),
      ),
      contentPadding: EdgeInsets.only(left: 20),
    ),
    textStyle: body2,
    menuStyle: MenuStyle(
      side: WidgetStatePropertyAll(
        BorderSide(color: AxisColors.blackPurple20),
      ),
      backgroundColor: WidgetStatePropertyAll(
        AxisColors.blackPurple30,
      ),
    ),
    dropdownMenuEntries: [
      DropdownMenuEntry(
        label: 'None',
        value: null,
        style: menuEntryStyle,
      ),
      ...entries,
    ],
    onSelected: (_) {
      setState(() {});
    },
  );
}

/// Confirms a new term before it is created, since creating one changes the
/// term calendar for everyone and cannot be undone from the dashboard.
class NewTermDialog extends StatefulWidget {
  final Set<String> existingNames;
  final String suggestedName;
  final DateTime startDate;
  final DateTime endDate;

  const NewTermDialog({
    required this.existingNames,
    required this.suggestedName,
    required this.startDate,
    required this.endDate,
    super.key,
  });

  @override
  State<NewTermDialog> createState() => _NewTermDialogState();
}

class _NewTermDialogState extends State<NewTermDialog> {
  late final TextEditingController nameController = TextEditingController(
    text: widget.suggestedName,
  );
  String? error;

  @override
  void dispose() {
    nameController.dispose();
    super.dispose();
  }

  void _create() {
    final name = nameController.text.trim();
    if (name.isEmpty) {
      setState(() => error = 'Enter a term name.');
    } else if (widget.existingNames.contains(name)) {
      setState(() => error = 'A term named "$name" already exists.');
    } else {
      Navigator.of(context).pop(name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dateFormat = DateFormat('d MMM yyyy');
    return Center(
      child: Container(
        width: min(420, MediaQuery.of(context).size.width - 32),
        foregroundDecoration: dialogForegroundDecoration,
        decoration: BoxDecoration(color: AxisColors.blackPurple50),
        child: Material(
          color: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Create new term', style: heading3),
                const SizedBox(height: 16),
                TextField(
                  key: const ValueKey('new-term-name'),
                  controller: nameController,
                  autofocus: true,
                  style: body2,
                  decoration: axisInputDecoration(labelText: 'Term name'),
                  onSubmitted: (_) => _create(),
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    error!,
                    style: body3.copyWith(color: Colors.redAccent),
                  ),
                ],
                const SizedBox(height: 16),
                Text(
                  'Runs ${dateFormat.format(widget.startDate)} to '
                  '${dateFormat.format(widget.endDate)}. Every student gets '
                  'an unallocated slot in the new term. This changes the term '
                  'calendar for everyone.',
                  style: body2,
                ),
                const SizedBox(height: 30),
                Row(
                  children: [
                    AxisNMButton(
                      onPressed: () => Navigator.of(context).pop(),
                      label: 'Cancel',
                    ),
                    const Spacer(),
                    AxisNMButton(onPressed: _create, label: 'Create'),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The level filter's options in menu order. Null stands for students with no
/// level recorded, who would otherwise be unreachable once a level is picked.
final List<StudentLevel?> termLevelFilterOptions = <StudentLevel?>[
  ...(StudentLevel.values.toList()
    ..sort((left, right) => left.label.compareTo(right.label))),
  null,
];

String termLevelFilterOptionLabel(StudentLevel? level) =>
    level?.label ?? 'No level';

/// The menu button's label: the selected levels in menu order, or a prompt.
String termLevelFilterLabel(Set<StudentLevel?> selected) => selected.isEmpty
    ? 'Select Levels'
    : [
        for (final option in termLevelFilterOptions)
          if (selected.contains(option)) termLevelFilterOptionLabel(option),
      ].join(', ');

/// Whether a student at [level] is shown. No selection shows everyone.
bool termLevelFilterMatches(
  StudentLevel? level,
  Set<StudentLevel?> selected,
) => selected.isEmpty || selected.contains(level);

/// A dropdown of level checkboxes. It stays open while levels are ticked, so
/// several can be chosen in one go.
class LevelFilterMenu extends StatelessWidget {
  final Set<StudentLevel?> selected;
  final ValueChanged<Set<StudentLevel?>> onChanged;

  const LevelFilterMenu({
    required this.selected,
    required this.onChanged,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final label = termLevelFilterLabel(selected);
    return MenuAnchor(
      style: MenuStyle(
        side: const WidgetStatePropertyAll(
          BorderSide(color: AxisColors.blackPurple20),
        ),
        backgroundColor: const WidgetStatePropertyAll(
          AxisColors.blackPurple30,
        ),
      ),
      menuChildren: [
        for (final option in termLevelFilterOptions)
          CheckboxMenuButton(
            key: ValueKey(
              'term-level-option-${termLevelFilterOptionLabel(option)}',
            ),
            value: selected.contains(option),
            closeOnActivate: false,
            style: menuEntryStyle,
            onChanged: (checked) => onChanged(
              checked == true
                  ? {...selected, option}
                  : ({...selected}..remove(option)),
            ),
            child: Text(termLevelFilterOptionLabel(option)),
          ),
        if (selected.isNotEmpty)
          MenuItemButton(
            key: const ValueKey('term-level-clear'),
            style: menuEntryStyle,
            leadingIcon: const Icon(Icons.close, size: 18),
            onPressed: () => onChanged(<StudentLevel?>{}),
            child: const Text('Clear levels'),
          ),
      ],
      builder: (context, controller, _) => Tooltip(
        message: selected.isEmpty ? '' : label,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 180, maxWidth: 320),
          child: OutlinedButton.icon(
            key: const ValueKey('term-level-filter'),
            onPressed: () =>
                controller.isOpen ? controller.close() : controller.open(),
            iconAlignment: IconAlignment.end,
            icon: const Icon(Icons.arrow_drop_down),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 48),
              foregroundColor: AxisColors.lilacPurple20,
              side: BorderSide(
                color: AxisColors.blackPurple30.withValues(alpha: 0.8),
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4),
              ),
              padding: const EdgeInsets.only(left: 20, right: 12),
            ),
            label: Text(
              label,
              style: body2,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
    );
  }
}

/// Sessions a student has left in the term: the term's allocation plus any
/// unused sessions carried over (not billed again), minus those attended.
class _RemainingSessionsLabel extends StatelessWidget {
  const _RemainingSessionsLabel({
    required this.balance,
    required this.unallocated,
  });

  final SessionBalance balance;
  final bool unallocated;

  @override
  Widget build(BuildContext context) {
    if (unallocated && balance.carriedIn == 0 && balance.used == 0) {
      return const SizedBox();
    }
    final lines = <String>[
      if (balance.carriedIn > 0)
        '${balance.carriedIn} carried over (not billed)',
      '${balance.used} of ${balance.available} used',
    ];
    return Tooltip(
      message:
          '${balance.allocated} allocated this term + ${balance.carriedIn} '
          'carried over = ${balance.available} available; '
          '${balance.used} attended.',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${balance.remaining}',
            style: body2.copyWith(
              color: balance.remaining <= 0 ? Colors.redAccent : null,
            ),
          ),
          Text(
            lines.join(' · '),
            style: caption.copyWith(color: AxisColors.blackPurple20),
          ),
        ],
      ),
    );
  }
}
