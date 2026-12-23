import 'dart:math';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/dialogs/eyedropper_dialog.dart';
import 'package:stickers/src/fonts_api/fonts_registry.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/fonts_search_page.dart';
import 'package:stickers/src/widgets/text_layer.dart';

import '../pages/fonts_manager_page.dart';

class TextEditingDialog extends StatefulWidget {
  final Function disableEditing;
  final TextEditingController controller;
  final FocusNode focusNode;
  final TextLayer parent;

  final GestureTapCallback? onDelete;

  final GlobalKey rbKey;

  const TextEditingDialog({
    super.key,
    required this.disableEditing,
    required this.controller,
    required this.focusNode,
    required this.parent,
    this.onDelete,
    required this.rbKey,
  });

  @override
  State<TextEditingDialog> createState() => _TextEditingDialogState();
}

class _TextEditingDialogState extends State<TextEditingDialog> {
  int page = 0;

  late final PageController _pageController;

  @override
  void initState() {
    page = FontsRegistry.indexOf(widget.parent.text.fontName);
    _pageController = PageController(viewportFraction: .25, initialPage: page);
    super.initState();
  }

  int _currentTool = 0;
  var _tools = <Widget>[];
  Color? _pickedColor;

  @override
  Widget build(BuildContext context) {
    return BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
      child: LayoutBuilder(builder: (context, constraints) {
        final isHorizontal = constraints.maxWidth > constraints.maxHeight;
        final fontSize = widget.parent.text.fontSize * (FontsRegistry.sizeMultiplier(widget.parent.text.fontName) ?? 1);
        // Same padding as the text layer
        final backgroundPadding = fontSize * 0.25;
        final textField = Padding(
          padding: const EdgeInsets.all(24.0),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              if (widget.parent.text.background.a != 0 && widget.controller.text.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(right: 3.0),
                  child: Center(
                    // Invisible copy of the text, to size the background like in the layer
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          left: -backgroundPadding,
                          right: -backgroundPadding,
                          top: -backgroundPadding,
                          bottom: -backgroundPadding,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: widget.parent.text.background,
                              borderRadius: BorderRadius.circular(backgroundPadding),
                            ),
                          ),
                        ),
                        Text(
                          widget.controller.text,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            inherit: false,
                            fontSize: fontSize,
                            color: Colors.transparent,
                            fontFamily: widget.parent.text.fontName,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(right: 3.0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  // Can be longer than the screen, like in the layer.
                  Flexible(
                    child: SingleChildScrollView(
                      primary: false,
                      physics: const NeverScrollableScrollPhysics(),
                      clipBehavior: Clip.none,
                      child: Text(
                        widget.controller.text,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          inherit: false,
                          fontSize: widget.parent.text.fontSize *
                              (FontsRegistry.sizeMultiplier(widget.parent.text.fontName) ?? 1),
                          foreground: Paint()
                            ..strokeJoin = StrokeJoin.round
                            ..strokeCap = StrokeCap.round
                            ..color = widget.parent.text.outlineColor
                            ..style = PaintingStyle.stroke
                            ..strokeWidth = widget.parent.text.outlineWidth,
                          fontFamily: widget.parent.text.fontName,
                        ),
                      ),
                    ),
                  ),
                ]),
              ),
              EditableText(
                autofocus: true,
                onChanged: (_) {
                  setState(() {});
                },
                onEditingComplete: () {
                  widget.disableEditing();
                },
                maxLines: null,
                cursorOpacityAnimates: true,
                scrollPhysics: const NeverScrollableScrollPhysics(),
                controller: widget.controller,
                textAlign: TextAlign.center,
                focusNode: widget.focusNode,
                style: TextStyle(
                  inherit: false,
                  fontSize: widget.parent.text.fontSize *
                      (FontsRegistry.sizeMultiplier(widget.parent.text.fontName) ?? 1),
                  color: widget.parent.text.textColor,
                  fontFamily: widget.parent.text.fontName,
                ),
                cursorColor: widget.parent.text.textColor,
                backgroundCursorColor: widget.parent.text.textColor,
              ),
            ],
          ),
        );
        final topActionBar = GestureDetector(
          onTap: () => widget.disableEditing(),
          behavior: HitTestBehavior.opaque,
          child: Row(
            mainAxisSize: MainAxisSize.max,
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 8.0, left: 12),
                child: IconButton(
                  tooltip: AppLocalizations.of(context)!.delete,
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onDelete?.call();
                  },
                  icon: Icon(Icons.delete),
                  color: Colors.white,
                ),
              ),
              Expanded(
                child: IgnorePointer(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12, top: 8.0),
                    child: Text(
                      AppLocalizations.of(context)!.done,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        fontSize: MediaQuery.of(context).textScaler.scale(18),
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
        final fontSelector = SizedBox(
          height: MediaQuery.of(context).textScaler.scale(15) + 24,
          child: PageView.builder(
            itemCount: FontsRegistry.fontCount + 1,
            onPageChanged: (page) {
              HapticFeedback.lightImpact();
              setState(() {});
              this.page = min(page, FontsRegistry.fontCount - 1);
              widget.parent.text.fontName = FontsRegistry.at(this.page).family;
            },
            pageSnapping: false,
            controller: _pageController,
            itemBuilder: (context, i) {
              if (i == FontsRegistry.fontCount) {
                return TextButton(
                    onPressed: () async {
                      final answer = settings.googleFonts.value ||
                          await showDialog(
                            context: context,
                            builder: (_) => GoogleFontsConfirmationDialog(),
                          );
                      if (!context.mounted) return;
                      if (answer != true) return;
                      Navigator.of(context)
                          .push(
                        MaterialPageRoute(
                          builder: (_) => FontsSearchPage(),
                        ),
                      )
                          .then((_) {
                        _pageController.animateToPage(
                          FontsRegistry.fontCount - 1,
                          duration: Duration(milliseconds: 300),
                          curve: Curves.ease,
                        );
                      });
                    },
                    child: Text(AppLocalizations.of(context)!.moreFonts));
              }
              return GestureDetector(
                onTap: () {
                  _pageController.animateToPage(
                    i,
                    duration: Duration(milliseconds: 150),
                    curve: Curves.easeInOutQuad,
                  );
                },
                child: FontPreview(
                  FontsRegistry.at(i),
                  active: page == i,
                ),
              );
            },
          ),
        );
        // The tools share the width and label size of the widest one, so they're evenly spaced.
        final toolLabels = [
          AppLocalizations.of(context)!.font,
          AppLocalizations.of(context)!.fontSize,
          AppLocalizations.of(context)!.color,
          AppLocalizations.of(context)!.outline,
          AppLocalizations.of(context)!.background,
        ];
        const toolLabelPadding = 4.0;
        final toolbarWidth = min((isHorizontal ? constraints.maxWidth / 2 : constraints.maxWidth) - 24, 512.0);
        final widestLabel = toolLabels.map((label) => _labelWidth(context, label)).reduce(max);
        final toolWidth = min(max(widestLabel + toolLabelPadding, 64.0), toolbarWidth / toolLabels.length);
        final toolLabelSize =
            LabeledIconButton.defaultLabelSize * min(1.0, (toolWidth - toolLabelPadding) / widestLabel);
        final actions = Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.max,
          children: [
            SizedBox(
              width: toolWidth,
              child: LabeledIconButton(
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 0),
                  child: Text(
                    "A",
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      fontFamily: "Lobster",
                      color: Colors.white,
                    ),
                  ),
                ),
                AppLocalizations.of(context)!.font,
                labelSize: toolLabelSize,
                active: _currentTool == 0,
                onTap: () {
                  _setTool(0);
                },
              ),
            ),
            SizedBox(
              width: toolWidth,
              child: LabeledIconButton(
                Padding(
                  padding: const EdgeInsets.all(3.0),
                  child: Icon(Icons.format_size, color: Colors.white),
                ),
                AppLocalizations.of(context)!.fontSize,
                labelSize: toolLabelSize,
                active: _currentTool == 1,
                onTap: () {
                  _setTool(1);
                },
              ),
            ),
            SizedBox(
              width: toolWidth,
              child: LabeledIconButton(
                Padding(
                  padding: const EdgeInsets.all(3.0),
                  child: Icon(Icons.palette, color: Colors.white),
                ),
                AppLocalizations.of(context)!.color,
                labelSize: toolLabelSize,
                active: _currentTool == 2,
                onTap: () {
                  _setTool(2);
                },
              ),
            ),
            SizedBox(
              width: toolWidth,
              child: LabeledIconButton(
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 0),
                  child: Stack(
                    children: [
                      Text(
                        "A",
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                          foreground: Paint()
                            ..style = PaintingStyle.stroke
                            ..strokeWidth = 3
                            ..color = Colors.white
                            ..strokeCap = StrokeCap.round
                            ..strokeJoin = StrokeJoin.round,
                        ),
                      ),
                      Text(
                        "A",
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                          color: Colors.black,
                        ),
                      ),
                    ],
                  ),
                ),
                AppLocalizations.of(context)!.outline,
                labelSize: toolLabelSize,
                active: _currentTool == 3,
                onTap: () {
                  _setTool(3);
                },
              ),
            ),
            SizedBox(
              width: toolWidth,
              child: LabeledIconButton(
                Padding(
                  padding: const EdgeInsets.all(3.0),
                  child: Icon(Icons.format_color_fill, color: Colors.white),
                ),
                AppLocalizations.of(context)!.background,
                labelSize: toolLabelSize,
                active: _currentTool == 4,
                onTap: () {
                  _setTool(4);
                },
              ),
            ),
          ],
        );
        final fontSizeSlider = Slider(
          thumbColor: Colors.white,
          activeColor: Colors.white,
          min: 10,
          max: 120,
          value: widget.parent.text.fontSize,
          onChanged: (newSize) {
            if (newSize == 10 || newSize == 120) {
              HapticFeedback.lightImpact();
            }
            setState(() {
              widget.parent.text.fontSize = newSize;
            });
          },
        );
        final outlineWidthSlider = Row(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 4, 0),
              child: Row(
                children: [
                  widget.parent.text.outlineColor == Colors.transparent
                      ? FilledButton(
                          onPressed: () {},
                          child: Text(AppLocalizations.of(context)!.off),
                        )
                      : FilledButton.tonal(
                          onPressed: () {
                            setState(() {
                              // Intentionally bypassing _setOutlineColor
                              widget.parent.text.outlineColor = Colors.transparent;
                            });
                          },
                          child: Text(AppLocalizations.of(context)!.off),
                        ),
                ],
              ),
            ),
            Expanded(
              child: Slider(
                thumbColor: Colors.white,
                activeColor: Colors.white,
                min: 0,
                max: 50,
                value: widget.parent.text.outlineWidth,
                onChanged: (newWidth) {
                  if (newWidth == 0 || newWidth == 10) {
                    HapticFeedback.lightImpact();
                  }
                  setState(() {
                    widget.parent.text.outlineWidth = newWidth;
                  });
                },
              ),
            ),
          ],
        );
        final textColorPicker = Padding(
          padding: const EdgeInsets.symmetric(vertical: 8.0),
          child: LayoutBuilder(builder: (context, constraints) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: colors
                      .getRange(0, (colors.length / 2).floor())
                      .map((c) => ColorButton(
                            c,
                            size: constraints.maxWidth / 10 - 4,
                            onTap: () => _setTextColor(c),
                            active: c == widget.parent.text.textColor,
                          ))
                      .toList(),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: colors
                      .getRange((colors.length / 2).floor() + 1, colors.length)
                      .map((c) => ColorButton(
                            size: constraints.maxWidth / 10 - 4,
                            c,
                            onTap: () => _setTextColor(c),
                            active: c == widget.parent.text.textColor,
                          ))
                      .toList(),
                ),
              ],
            );
          }),
        );
        final outlineColorPicker = Padding(
          padding: const EdgeInsets.symmetric(vertical: 8.0),
          child: LayoutBuilder(builder: (context, constraints) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: colors
                      .getRange(0, (colors.length / 2).floor())
                      .map((c) => ColorButton(
                            c,
                            size: constraints.maxWidth / 10 - 4,
                            onTap: () => _setOutlineColor(c),
                            active: c == widget.parent.text.outlineColor,
                          ))
                      .toList(),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: colors
                      .getRange((colors.length / 2).floor() + 1, colors.length)
                      .map((c) => ColorButton(
                            size: constraints.maxWidth / 10 - 4,
                            c,
                            onTap: () => _setOutlineColor(c),
                            active: c == widget.parent.text.outlineColor,
                          ))
                      .toList(),
                ),
              ],
            );
          }),
        );

        final backgroundColorPicker = Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8.0),
              child: LayoutBuilder(builder: (context, constraints) {
                final half = (colors.length / 2).floor();
                Widget row(Iterable<Color> cs) => Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: cs
                          .map((c) => ColorButton(
                                c,
                                size: constraints.maxWidth / 10 - 4,
                                onTap: () => _setBackgroundColor(c),
                                active: c == widget.parent.text.background,
                              ))
                          .toList(),
                    );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [row(colors.getRange(0, half)), row(colors.getRange(half + 1, colors.length))],
                );
              }),
            ),
            // Same height as the outline width row so the toolbar doesn't jump between tools.
            SizedBox(
              height: 48,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 4, 0),
                  child: widget.parent.text.background.a == 0
                      ? FilledButton(
                          onPressed: () {},
                          child: Text(AppLocalizations.of(context)!.off),
                        )
                      : FilledButton.tonal(
                          onPressed: () {
                            setState(() {
                              widget.parent.text.background = Colors.transparent;
                            });
                          },
                          child: Text(AppLocalizations.of(context)!.off),
                        ),
                ),
              ),
            ),
          ],
        );

        final outlineConfigurator = Column(
          children: [outlineColorPicker, outlineWidthSlider],
        );

        _tools = [fontSelector, fontSizeSlider, textColorPicker, outlineConfigurator, backgroundColorPicker];

        final toolbar = Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 512),
                child: Column(
                  children: [
                    AnimatedSwitcher(
                        duration: Duration(milliseconds: 150), child: _tools[_currentTool]),
                    actions,
                  ],
                ),
              ),
            ],
          ),
        );

        return isHorizontal
            ? SizedBox(
                child: Row(
                  children: [
                    Expanded(child: textField),
                    Expanded(
                        child: SingleChildScrollView(
                      child: Column(
                        children: [
                          topActionBar,
                          toolbar,
                        ],
                      ),
                    ))
                  ],
                ),
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.start,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  topActionBar,
                  Expanded(
                      child: SingleChildScrollView(
                    reverse: true,
                    child: textField,
                  )),
                  toolbar,
                  SizedBox(
                    height: 16,
                  )
                ],
              );
      }),
    );
  }

  double _labelWidth(BuildContext context, String label) {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: DefaultTextStyle.of(context).style.copyWith(fontSize: LabeledIconButton.defaultLabelSize),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  void _setTool(int tool) {
    setState(() {});
    HapticFeedback.lightImpact();
    _currentTool = tool;
  }

  void _setTextColor(Color color) async {
    if (color == Colors.transparent) {
      _pickedColor = await showDialog(
          context: context,
          builder: (context) => EyedropperDialog(
              widget.rbKey.currentContext!.findRenderObject() as RenderRepaintBoundary));
      if (_pickedColor == null || !mounted) return;
      color = _pickedColor!;
    }
    setState(() {
      widget.parent.text.textColor = color;
    });
  }

  void _setOutlineColor(Color color) async {
    if (color == Colors.transparent) {
      _pickedColor = await showDialog(
          context: context,
          builder: (context) => EyedropperDialog(
              widget.rbKey.currentContext!.findRenderObject() as RenderRepaintBoundary));
      if (_pickedColor == null || !mounted) return;
      color = _pickedColor!;
    }
    setState(() {
      widget.parent.text.outlineColor = color;
    });
  }

  void _setBackgroundColor(Color color) async {
    if (color == Colors.transparent) {
      _pickedColor = await showDialog(
          context: context,
          builder: (context) => EyedropperDialog(
              widget.rbKey.currentContext!.findRenderObject() as RenderRepaintBoundary));
      if (_pickedColor == null || !mounted) return;
      color = _pickedColor!;
    }
    setState(() {
      widget.parent.text.background = color;
    });
  }
}

class LabeledIconButton extends StatelessWidget {
  final Widget icon;
  final String label;
  final bool active;

  final double labelSize;

  final GestureDoubleTapCallback? onTap;

  static const defaultLabelSize = 14.0;

  const LabeledIconButton(
    this.icon,
    this.label, {
    super.key,
    this.active = false,
    this.onTap,
    this.labelSize = defaultLabelSize,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedContainer(
                  duration: Duration(milliseconds: 200),
                  // Only the icon grows, so the labels keep the same size
                  transform: Matrix4.identity() * (active ? 1.3 : 1.0),
                  transformAlignment: Alignment.center,
                  curve: Curves.ease,
                  padding: EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(100),
                    color: active ? Theme.of(context).colorScheme.primary.withAlpha(100) : null,
                  ),
                  child: icon),
              Padding(
                padding: const EdgeInsets.only(top: 8.0),
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(color: Colors.white, fontSize: labelSize),
                ),
              )
            ],
          ),
        ));
  }
}

class ColorButton extends StatelessWidget {
  final Color color;
  final GestureTapCallback? onTap;
  final bool active;

  final double? size;

  const ColorButton(
    this.color, {
    super.key,
    this.onTap,
    required this.active,
    this.size,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(2.0),
        child: Container(
          height: size ?? 23,
          width: size ?? 23,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            color: color,
            border: Border.all(
              color: (active && color != Colors.transparent)
                  ? Theme.of(context).colorScheme.primary
                  : Colors.transparent,
              width: 3,
            ),
          ),
          child: color == Colors.transparent ? Icon(Icons.colorize) : null,
        ),
      ),
    );
  }
}
