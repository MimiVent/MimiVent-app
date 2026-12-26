import 'package:flutter/material.dart';

/// 轻量列表行组件，替代 Material [ListTile] / [SwitchListTile] / [ExpansionTile]，
/// 避免在当前固定构建 SDK 中触发 `Ink` 状态在 `deactivate()` 阶段提前 `dispose()` 的框架异常。
class AppListTile extends StatelessWidget {
  const AppListTile({
    super.key,
    this.leading,
    this.title,
    this.subtitle,
    this.trailing,
    this.contentPadding,
    this.onTap,
    this.enabled = true,
    this.selected = false,
    this.textColor,
  });

  final Widget? leading;
  final Widget? title;
  final Widget? subtitle;
  final Widget? trailing;
  final EdgeInsetsGeometry? contentPadding;
  final VoidCallback? onTap;
  final bool enabled;
  final bool selected;
  final Color? textColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tileTheme = theme.listTileTheme;
    final disabledColor = colors.onSurface.withOpacity(0.38);
    final titleColor = !enabled
        ? disabledColor
        : selected
            ? (tileTheme.selectedColor ?? colors.primary)
            : (textColor ?? tileTheme.textColor ?? colors.onSurface);
    final subtitleColor = !enabled
        ? disabledColor
        : selected
            ? (tileTheme.selectedColor ?? colors.primary)
            : (textColor ?? tileTheme.textColor ?? colors.onSurfaceVariant);
    final iconColor = !enabled
        ? disabledColor
        : selected
            ? (tileTheme.selectedColor ?? colors.primary)
            : (tileTheme.iconColor ?? colors.onSurfaceVariant);
    final titleStyle =
        (tileTheme.titleTextStyle ?? theme.textTheme.bodyLarge ?? const TextStyle(fontSize: 16))
            .copyWith(color: titleColor);
    final subtitleStyle =
        (tileTheme.subtitleTextStyle ?? theme.textTheme.bodyMedium ?? const TextStyle(fontSize: 14))
            .copyWith(color: subtitleColor);
    final resolvedPadding = contentPadding ??
        tileTheme.contentPadding ??
        const EdgeInsets.symmetric(horizontal: 16, vertical: 8);

    return Semantics(
      selected: selected,
      enabled: enabled,
      button: onTap != null,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: resolvedPadding,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (leading != null) ...[
                    IconTheme.merge(
                      data: IconThemeData(color: iconColor),
                      child: leading!,
                    ),
                    const SizedBox(width: 16),
                  ],
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (title != null)
                          DefaultTextStyle.merge(
                            style: titleStyle,
                            child: title!,
                          ),
                        if (subtitle != null) ...[
                          if (title != null) const SizedBox(height: 2),
                          DefaultTextStyle.merge(
                            style: subtitleStyle,
                            child: subtitle!,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 12),
                    IconTheme.merge(
                      data: IconThemeData(color: iconColor),
                      child: trailing!,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AppSwitchListTile extends StatelessWidget {
  const AppSwitchListTile({
    super.key,
    this.title,
    this.subtitle,
    this.contentPadding,
    required this.value,
    required this.onChanged,
  });

  final Widget? title;
  final Widget? subtitle;
  final EdgeInsetsGeometry? contentPadding;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return AppListTile(
      contentPadding: contentPadding,
      title: title,
      subtitle: subtitle,
      enabled: onChanged != null,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      trailing: Switch(
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}

class AppExpansionTile extends StatefulWidget {
  const AppExpansionTile({
    super.key,
    this.leading,
    required this.title,
    this.subtitle,
    this.children = const <Widget>[],
    this.tilePadding,
    this.childrenPadding,
    this.initiallyExpanded = false,
    this.onExpansionChanged,
  });

  final Widget? leading;
  final Widget title;
  final Widget? subtitle;
  final List<Widget> children;
  final EdgeInsetsGeometry? tilePadding;
  final EdgeInsetsGeometry? childrenPadding;
  final bool initiallyExpanded;
  final ValueChanged<bool>? onExpansionChanged;

  @override
  State<AppExpansionTile> createState() => _AppExpansionTileState();
}

class _AppExpansionTileState extends State<AppExpansionTile>
    with SingleTickerProviderStateMixin {
  static final Animatable<double> _easeInTween =
      CurveTween(curve: Curves.easeIn);
  static final Animatable<double> _halfTween =
      Tween<double>(begin: 0.0, end: 0.5);

  late final AnimationController _controller;
  late final Animation<double> _iconTurns;
  late final Animation<double> _heightFactor;
  bool _isExpanded = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 200),
      vsync: this,
    );
    _heightFactor = _controller.drive(_easeInTween);
    _iconTurns = _controller.drive(_halfTween.chain(_easeInTween));
    _isExpanded =
        PageStorage.maybeOf(context)?.readState(context) as bool? ??
            widget.initiallyExpanded;
    if (_isExpanded) {
      _controller.value = 1.0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _toggle() {
    setState(() {
      _isExpanded = !_isExpanded;
      if (_isExpanded) {
        _controller.forward();
      } else {
        _controller.reverse().then((_) {
          if (mounted) {
            setState(() {});
          }
        });
      }
      PageStorage.maybeOf(context)?.writeState(context, _isExpanded);
    });
    widget.onExpansionChanged?.call(_isExpanded);
  }

  @override
  Widget build(BuildContext context) {
    final closed = !_isExpanded && _controller.isDismissed;
    final body = closed
        ? null
        : Padding(
            padding: widget.childrenPadding ?? EdgeInsets.zero,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: widget.children,
            ),
          );

    return AnimatedBuilder(
      animation: _controller.view,
      builder: (context, child) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppListTile(
              contentPadding: widget.tilePadding,
              leading: widget.leading,
              title: widget.title,
              subtitle: widget.subtitle,
              trailing: RotationTransition(
                turns: _iconTurns,
                child: const Icon(Icons.expand_more),
              ),
              onTap: _toggle,
            ),
            ClipRect(
              child: Align(
                alignment: Alignment.center,
                heightFactor: _heightFactor.value,
                child: child,
              ),
            ),
          ],
        );
      },
      child: body,
    );
  }
}
