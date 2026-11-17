part of axis_dashboard;

final menuEntryStyle = ButtonStyle(
  foregroundColor: WidgetStatePropertyAll(
    AxisColors.lilacPurple20,
  ),
  textStyle: WidgetStatePropertyAll(buttonLabel),
  backgroundColor: WidgetStateColor.resolveWith((states) {
    if (states.contains(WidgetState.hovered)) {
      return Color.alphaBlend(
        AxisColors.lilacPurple20.withValues(alpha: 0.1),
        AxisColors.blackPurple30,
      );
    } else {
      return AxisColors.blackPurple30;
    }
  }),
);

final BoxDecoration dialogForegroundDecoration = BoxDecoration(
  borderRadius: BorderRadius.circular(10),
  border: Border.all(color: AxisColors.blackPurple20),
);

final Color axisControlSurfaceColor = AxisColors.blackPurple30.withValues(
  alpha: 0.3,
);
final Color axisControlSelectedSurfaceColor = AxisColors.blackPurple30
    .withValues(alpha: 0.55);
const BorderSide axisControlBorderSide = BorderSide(
  color: AxisColors.blackPurple20,
);

final ChipThemeData axisChipTheme = ChipThemeData(
  backgroundColor: axisControlSurfaceColor,
  selectedColor: axisControlSelectedSurfaceColor,
  disabledColor: AxisColors.blackPurple50.withValues(alpha: 0.45),
  labelStyle: buttonLabel,
  secondaryLabelStyle: buttonLabel.copyWith(
    color: AxisColors.lilacPurple20,
  ),
  checkmarkColor: AxisColors.lilacPurple20,
  deleteIconColor: AxisColors.blackPurple20,
  iconTheme: const IconThemeData(
    color: AxisColors.blackPurple20,
    size: 18,
  ),
  side: axisControlBorderSide,
  shape: const StadiumBorder(),
  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
);

final InputDecorationTheme axisInputDecorationTheme = InputDecorationTheme(
  filled: true,
  fillColor: AxisColors.blackPurple30.withValues(alpha: 0.35),
  isDense: true,
  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
  hintStyle: body2.copyWith(
    color: AxisColors.white50.withValues(alpha: 0.32),
  ),
  labelStyle: body2,
  floatingLabelStyle: body2.copyWith(color: AxisColors.lilacPurple20),
  prefixIconColor: AxisColors.blackPurple20,
  suffixIconColor: AxisColors.blackPurple20,
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(
      color: AxisColors.lilacPurple50.withValues(alpha: 0.7),
    ),
  ),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(
      color: AxisColors.lilacPurple20,
      width: 1.5,
    ),
  ),
  disabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(
      color: AxisColors.blackPurple20.withValues(alpha: 0.35),
    ),
  ),
  errorBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: Colors.redAccent),
  ),
  focusedErrorBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: Colors.redAccent, width: 1.5),
  ),
);

InputDecoration axisInputDecoration({
  String? hintText,
  String? labelText,
  Widget? prefixIcon,
  Widget? suffixIcon,
  bool isDense = true,
}) => InputDecoration(
  hintText: hintText,
  labelText: labelText,
  prefixIcon: prefixIcon,
  suffixIcon: suffixIcon,
  isDense: isDense,
);

class AxisControlTheme extends StatelessWidget {
  final Widget child;

  const AxisControlTheme({required this.child, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        chipTheme: axisChipTheme,
        inputDecorationTheme: axisInputDecorationTheme,
        checkboxTheme: CheckboxThemeData(
          side: const BorderSide(color: AxisColors.blackPurple20),
          checkColor: const WidgetStatePropertyAll(AxisColors.blackPurple50),
          fillColor: WidgetStateColor.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? AxisColors.lilacPurple20
                : Colors.transparent,
          ),
        ),
        switchTheme: SwitchThemeData(
          thumbColor: WidgetStateColor.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? AxisColors.lilacPurple20
                : AxisColors.blackPurple20,
          ),
          trackColor: WidgetStateColor.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? AxisColors.lilacPurple50.withValues(alpha: 0.75)
                : AxisColors.blackPurple30,
          ),
          trackOutlineColor: const WidgetStatePropertyAll(
            AxisColors.blackPurple20,
          ),
        ),
      ),
      child: DefaultTextStyle.merge(
        style: body2,
        child: child,
      ),
    );
  }
}

Widget axisIcon(IconData iconData) => Icon(
  iconData,
  color: AxisColors.blackPurple30.withValues(alpha: 0.4),
);
