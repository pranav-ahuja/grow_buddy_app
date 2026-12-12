import 'package:flutter/material.dart';
import 'package:grow_buddy_app/GB_Pages/GB_Classes/GB_Attendance/GB_AttendanceWidgets.dart';
import 'package:grow_buddy_app/GB_Pages/GB_Classes/GB_ClassModels.dart';
import 'package:grow_buddy_app/GB_Pages/GB_HomeScreen/GB_HomeWidgets.dart';
import 'package:grow_buddy_app/GB_Utilities/GB_Common_Utilities/GB_Constants.dart';

/// "Select Class and Download Attendance" — the sheet "Download Report" opens,
/// after Figma frame `2081-8079`.
///
/// It mirrors [GB_AttendanceClassPicker]'s frame, but each class carries a
/// checkbox and the sheet is multi-select: it returns the classes ticked when
/// "Download Attendance Report" is pressed, or null if it was dismissed.
class GB_AttendanceDownloadSheet extends StatefulWidget {
  const GB_AttendanceDownloadSheet({
    super.key,
    required this.classes,
    required this.countsFor,
  });

  final List<GB_ClassInfo> classes;
  final GB_AttendanceDayCounts Function(GB_ClassInfo) countsFor;

  static Future<List<GB_ClassInfo>?> show(
    BuildContext context, {
    required List<GB_ClassInfo> classes,
    required GB_AttendanceDayCounts Function(GB_ClassInfo) countsFor,
  }) {
    return showModalBottomSheet<List<GB_ClassInfo>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: kAttendanceSheetBarrierColor,
      builder: (BuildContext context) => GB_AttendanceDownloadSheet(
        classes: classes,
        countsFor: countsFor,
      ),
    );
  }

  @override
  State<GB_AttendanceDownloadSheet> createState() =>
      _GB_AttendanceDownloadSheetState();
}

class _GB_AttendanceDownloadSheetState
    extends State<GB_AttendanceDownloadSheet> {
  /// The ids ticked so far, kept apart from the class list so an order change
  /// cannot lose a selection.
  final Set<String> _selected = <String>{};

  void _toggle(String classId) {
    setState(() {
      if (!_selected.add(classId)) _selected.remove(classId);
    });
  }

  @override
  Widget build(BuildContext context) {
    final double maxHeight = MediaQuery.of(context).size.height * 0.72;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: kSheetHorizontalPadding),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: maxHeight < kAttendanceSheetMaxHeight
              ? maxHeight
              : kAttendanceSheetMaxHeight,
        ),
        child: Container(
          decoration: const BoxDecoration(
            color: kPrimaryColor2,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(kSheetTopRadius),
            ),
            border: Border(
              top: BorderSide(color: kAttendanceSheetBorderColor),
              left: BorderSide(color: kAttendanceSheetBorderColor),
              right: BorderSide(color: kAttendanceSheetBorderColor),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 15.0),
              Container(
                width: 32.0,
                height: 4.0,
                decoration: BoxDecoration(
                  color: kAttendanceSheetGrabberColor,
                  borderRadius: BorderRadius.circular(kPillButtonRadius),
                ),
              ),
              const SizedBox(height: 32.0),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16.0),
                child: Text(
                  "Select Class and Download Attendance",
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16.0,
                    height: 24.0 / 16.0,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.0256,
                    color: kAttendanceOutlineColor,
                  ),
                ),
              ),
              const SizedBox(height: 20.0),
              const Divider(
                height: 1.0,
                thickness: 1.0,
                indent: 16.0,
                endIndent: 16.0,
                color: kSheetHandleColor,
              ),
              Flexible(
                child: widget.classes.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(24.0),
                        child: Text(
                          "No classes yet.",
                          style: TextStyle(color: kHomeSubtitleTextColor),
                        ),
                      )
                    : ListView(
                        shrinkWrap: true,
                        padding:
                            const EdgeInsets.fromLTRB(20.0, 31.0, 20.0, 0.0),
                        children: [
                          for (final GB_ClassInfo classInfo in widget.classes)
                            GB_ClassTile(
                              classInfo: classInfo,
                              subtitle: widget.countsFor(classInfo).caption,
                              onTap: () => _toggle(classInfo.id),
                              // The tile's own tap toggles the row, so the box
                              // is a display of state, not a second target that
                              // could disagree with it.
                              trailing: IgnorePointer(
                                child: Checkbox(
                                  value: _selected.contains(classInfo.id),
                                  onChanged: (_) {},
                                  visualDensity: VisualDensity.compact,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  activeColor: kHomeAccentColor,
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20.0, 20.0, 20.0, 24.0),
                child: SizedBox(
                  width: double.infinity,
                  height: 44.0,
                  child: ElevatedButton(
                    onPressed: _selected.isEmpty
                        ? null
                        : () => Navigator.of(context).pop(
                              widget.classes
                                  .where((GB_ClassInfo c) =>
                                      _selected.contains(c.id))
                                  .toList(),
                            ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: kHomeAccentColor,
                      foregroundColor: kPrimaryColor2,
                      disabledBackgroundColor: kAttendanceDownloadDisabledColor,
                      disabledForegroundColor: kPrimaryColor2,
                      elevation: 0.0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(kClassTileRadius),
                      ),
                    ),
                    child: const Text(
                      "Download Attendance Report",
                      style: TextStyle(
                        fontSize: 14.0,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 0.1,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
