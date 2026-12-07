library axis_dashboard;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';

import 'package:arm_tooling/arm_tooling.dart';
import 'package:axis_invoice_document/axis_invoice_document.dart' as doc;
import 'package:citadel_conduit_sdk/citadel_conduit_sdk.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import 'package:web/web.dart' as web;
import 'package:data_table_2/data_table_2.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_ui_auth/firebase_ui_auth.dart' as auth_ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, rootBundle;
import 'package:flutter_neumorphic_plus/flutter_neumorphic.dart';
import 'package:http/http.dart' as http;
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;
import 'options.dart';
import 'utils/financial_chart_scale.dart';

part './pages/dashboard.dart';
part './pages/syllabus.dart';
part './pages/students.dart';
part './pages/teachers.dart';
part './pages/teacher_details.dart';
part './pages/login.dart';
part './pages/invoicing.dart';
part './pages/invoice_mail_tracking.dart';
part './pages/invoice_mail_reports.dart';
part './pages/student_details.dart';
part './pages/term_details.dart';
part './pages/onboarding_page.dart';
part './pages/dev_screen.dart';
part './pages/financials.dart';

part './components/navbar.dart';
part './components/protected_page.dart';
part './components/attendance_dialog.dart';
part './components/register_for_class_dialog.dart';
part './components/withdraw_from_class_dialog.dart';
part './components/student_info_dialog.dart';
part './components/future_builder_template.dart';
part './components/class_creation_dialog.dart';
part './components/teacher_creation_dialog.dart';
part './components/invoice.dart';
part './components/editable_invoice_dialog.dart';
part './components/manual_invoice_dialog.dart';
part './components/invoice_dashboard_table.dart';
part './components/invoice_send_confirmation_dialog.dart';
part './operations/invoice_mail_jobs.dart';
part './components/term_report_widget.dart';
part './components/axis_data_table.dart';
part './components/skeleton.dart';

part './design_system/colors.dart';
part './design_system/text_styles.dart';
part './design_system/components/button.dart';
part './design_system/components/card.dart';
part './design_system/components/dropdown_button.dart';
part './design_system/styles.dart';

part './schemas/schemas.dart';
part './schemas/teacher_data.dart';
part './schemas/student_data.dart';
part './schemas/class_data.dart';
part './schemas/archived_attendance_sheet.dart';
part './schemas/global_state.dart';
part './schemas/onboarding_student_data.dart';
part './schemas/term_allocation.dart';
part './schemas/term_data.dart';
part './domain/models/temporal_billing.dart';
part './schemas/invoice_entry.dart';
part './schemas/invoice_status.dart';
part './schemas/invoice_lifecycle.dart';
part './schemas/student_invoice_data.dart';
part './schemas/teacher_invoice_data.dart';
part './schemas/class_template.dart';

part './operations/compute_student_attendance.dart';
part './operations/session_balance.dart';
part './operations/generate_term_report.dart';
part './operations/calculate_teacher_payout.dart';
part './operations/onboard_student.dart';
part './operations/register_class.dart';
part './operations/withdraw_class.dart';
part './operations/load_user.dart';
part './operations/invoice_dispatch.dart';
part './operations/teacher_pay.dart';
part './operations/teacher_reports.dart';
part './operations/attendance_sheet_export.dart';

part './data/repositories/class_roster_repository.dart';
part './data/dashboard_cache.dart';

part './utils/utils.dart';

part './firebase/firestore.dart';
part './firebase/auth.dart';
part './arm/arm.dart';
part './arm/arm_server_intake_sink.dart';
part './conduit/conduit.dart';

String role = '';
bool isAdmin = false;
final StudentAttendanceStore studentAttendanceStore = StudentAttendanceStore();
void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(options: options);
  initializeArmClient();

  await ArmBootstrap.runGuarded(
    client: armClient,
    body: () async {
      try {
        firestore;
        await connectDebugAuthEmulator();
        await initializeConduit();
        armClient.addBreadcrumb(
          'Firebase services initialized',
          category: 'startup',
        );
        if (kDebugMode) {
          role = 'admin';
          await auth.signInWithEmailAndPassword(
            email: 'admin@gmail.com',
            password: 'admin123',
          );
          isAdmin = true;
          identifyConduitUser(auth.currentUser);
          armClient.addBreadcrumb(
            'Signed into debug admin account',
            category: 'auth',
          );
        }
      } catch (e, st) {
        debugPrint('$e\n$st');
        await armClient.captureException(
          error: e,
          stackTrace: st,
          feature: 'app_bootstrap',
          operation: 'initialize_runtime',
          severity: ArmSeverity.serious,
          category: 'startup',
          handled: true,
        );
      }
      runApp(const AxisDashboardApp());
    },
  );
}

enum Routes {
  dashboard(
    '/dashboard',
    'Dashboard',
    ['student', 'teacher', 'admin'],
    Icons.dashboard,
  ),
  login('/login', 'Login', [], Icons.account_circle),
  syllabus(
    '/syllabus',
    'Attendance',
    ['teacher', 'admin'],
    Icons.checklist,
  ),
  students(
    '/students',
    'Students',
    ['teacher', 'admin'],
    Icons.school,
  ),
  invoicing(
    '/invoicing',
    'Billings',
    ['admin'],
    Icons.request_quote,
  ),
  teachers(
    '/teachers',
    'Teachers',
    ['admin'],
    Icons.groups,
  ),
  termDetails(
    '/termDetails',
    'Term Details',
    ['admin'],
    Icons.table_chart,
  ),
  onboarding(
    '/onboarding',
    'Onboarding',
    [],
    Icons.verified_user,
  ),
  dev(
    '/dev',
    'Dev',
    [],
    Icons.code,
  ),
  metrics(
    '/metrics',
    'Metrics',
    ['admin'],
    Icons.bar_chart,
  );

  final String slug;
  final String label;
  final List<String> requiredRoles;
  final IconData icon;

  const Routes(this.slug, this.label, this.requiredRoles, this.icon);
}

/// The [Routes] entry a route name belongs to: its own (`/teachers`), or the
/// one it sits under (`/teachers/<teacherId>` belongs to `/teachers`), so a
/// sub-page needs the same role as its parent.
Routes? routeForName(String? name) {
  if (name == null) return null;
  final path = Uri.tryParse(name)?.path ?? name;
  for (final route in Routes.values) {
    if (path == route.slug || path.startsWith('${route.slug}/')) return route;
  }
  return null;
}

/// The link to a teacher's details page, e.g. `/teachers/abc?term=2`. The
/// term is the one the Teachers page was showing.
String teacherDetailsPath(String teacherId, {int? termIndex}) => Uri(
  path: '${Routes.teachers.slug}/${Uri.encodeComponent(teacherId)}',
  queryParameters: termIndex == null ? null : {'term': '$termIndex'},
).toString();

/// Routes with a parameter in the path. A teacher's details page loads from
/// the ID in its link alone, so a browser refresh or a shared link opens the
/// same teacher (once signed in) instead of the dashboard.
Route<void>? generateAppRoute(RouteSettings settings) {
  final uri = Uri.tryParse(settings.name ?? '');
  if (uri == null) return null;
  final segments = uri.pathSegments;
  if (segments.length == 2 &&
      '/${segments[0]}' == Routes.teachers.slug &&
      segments[1].isNotEmpty) {
    return MaterialPageRoute<void>(
      settings: settings,
      builder: (_) => ProtectedPage(
        redirectOnIncorrectRole: Routes.dashboard,
        child: TeacherDetailsPage(
          teacherId: segments[1],
          initialTermIndex: int.tryParse(uri.queryParameters['term'] ?? ''),
        ),
      ),
    );
  }
  return null;
}

/// The app's fixed routes, by name.
Map<String, WidgetBuilder> appRoutes() => {
  if (kDebugMode) Routes.dev.slug: (_) => const DevScreen(),
  Routes.onboarding.slug: (_) => const OnboardingPage(),
  Routes.dashboard.slug: (_) => ProtectedPage(
    redirectOnIncorrectRole: Routes.login,
    child: const DashboardPage(),
  ),
  Routes.syllabus.slug: (_) => ProtectedPage(
    redirectOnIncorrectRole: Routes.dashboard,
    child: SyllabusPage(),
  ),
  Routes.teachers.slug: (_) => ProtectedPage(
    redirectOnIncorrectRole: Routes.dashboard,
    child: const TeachersPage(),
  ),
  Routes.invoicing.slug: (_) => ProtectedPage(
    redirectOnIncorrectRole: Routes.dashboard,
    child: const InvoicingPage(),
  ),
  Routes.termDetails.slug: (_) => ProtectedPage(
    redirectOnIncorrectRole: Routes.dashboard,
    child: const TermDetailsPage(),
  ),
  Routes.metrics.slug: (_) => ProtectedPage(
    redirectOnIncorrectRole: Routes.dashboard,
    child: const MetricsPage(),
  ),
  Routes.login.slug: (_) => LoginPage(),
};

/// A link to a page that has no route here (such as `/#/students`, which
/// only opens from a student's row, or `/#/dev` in a release build) opens
/// the dashboard instead of failing. The dashboard sends signed-out users
/// to the login page.
Route<void> unknownRouteFallback(RouteSettings settings) => MaterialPageRoute(
  settings: RouteSettings(name: Routes.dashboard.slug),
  builder: (_) => ProtectedPage(
    redirectOnIncorrectRole: Routes.login,
    child: const DashboardPage(),
  ),
);

class AxisDashboardApp extends StatefulWidget {
  const AxisDashboardApp({super.key});

  @override
  State<StatefulWidget> createState() => AxisDashboardAppState();
}

class AxisDashboardAppState extends State<AxisDashboardApp> {
  @override
  Widget build(BuildContext context) {
    return TooltipVisibility(
      visible: false,
      child: MaterialApp(
        initialRoute: kDebugMode ? Routes.dev.slug : Routes.login.slug,
        debugShowCheckedModeBanner: false,
        navigatorObservers: [armNavigationObserver],
        builder: (context, child) => ArmCaptureBoundary(
          controller: armCaptureBoundaryController,
          child: child ?? const SizedBox.shrink(),
        ),
        routes: appRoutes(),
        onGenerateRoute: generateAppRoute,
        onUnknownRoute: unknownRouteFallback,
        theme: ThemeData(
          iconButtonTheme: IconButtonThemeData(
            style: ButtonStyle(
              backgroundColor: WidgetStateColor.resolveWith((states) {
                if (states.contains(WidgetState.pressed)) {
                  return AxisColors.blackPurple30.withValues(alpha: 0.35);
                } else if (states.contains(WidgetState.hovered)) {
                  return AxisColors.blackPurple30.withValues(alpha: 0.4);
                } else {
                  return Colors.transparent;
                }
              }),
              iconColor: WidgetStatePropertyAll(
                AxisColors.blackPurple20,
              ),
            ),
          ),
          appBarTheme: AppBarTheme(
            backgroundColor: AxisColors.blackPurple50,
            shape: Border(
              bottom: BorderSide(color: AxisColors.blackPurple30Blur),
            ),
          ),
          dropdownMenuTheme: DropdownMenuThemeData(
            inputDecorationTheme: InputDecorationTheme(
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(20),
                borderSide: BorderSide(color: AxisColors.blackPurple20),
              ),

              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(20),
                borderSide: BorderSide(color: AxisColors.blackPurple20),
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(20),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
