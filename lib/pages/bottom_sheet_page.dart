import 'package:flutter/material.dart';

class BottomSheetPage<T> extends Page<T> {
  final Widget child;
  final bool showDragHandle;
  final bool useSafeArea;

  const BottomSheetPage({
    required this.child,
    this.showDragHandle = false,
    this.useSafeArea = true,
    super.key,
  });

  @override
  Route<T> createRoute(BuildContext context) => ModalBottomSheetRoute<T>(
    settings: this,
    isScrollControlled: true,
    showDragHandle: showDragHandle,
    useSafeArea: useSafeArea,
    isDismissible: true,
    enableDrag: false,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18.0)),
    ),
    builder:
        (context) => LayoutBuilder(
          builder: (context, constraints) {
            final keyboardInset = MediaQuery.of(context).viewInsets.bottom;
            final availableHeight = constraints.maxHeight - keyboardInset;
            final sheetHeight =
                keyboardInset > 0
                    ? (availableHeight * 0.92).clamp(240.0, availableHeight)
                    : (availableHeight * 0.65).clamp(280.0, availableHeight);
            return Padding(
              padding: EdgeInsets.only(bottom: keyboardInset),
              child: SizedBox(height: sheetHeight, child: child),
            );
          },
        ),
  );
}
