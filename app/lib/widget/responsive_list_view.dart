import 'package:flutter/material.dart';
import 'package:localsend_app/util/ui/nav_bar_padding.dart';
import 'package:localsend_app/widget/responsive_builder.dart';

class ResponsiveListView extends StatelessWidget {
  static const defaultMaxWidth = 600.0;

  /// Leaves more room for settings rows and device lists on tablets and desktops.
  static double maxWidthFor(double availableWidth) {
    if (availableWidth >= 1000) {
      return 860;
    }
    if (availableWidth >= 700) {
      return 720;
    }
    return defaultMaxWidth;
  }

  /// When null, the maximum width follows the available window width.
  final double? maxWidth;
  final ScrollController? controller;
  final EdgeInsets padding;
  final EdgeInsets desktopPadding;
  final List<Widget>? children;
  final Widget? child;
  final int? itemCount;
  final IndexedWidgetBuilder? itemBuilder;

  const ResponsiveListView.single({
    this.maxWidth,
    this.controller,
    required this.padding,
    EdgeInsets? tabletPadding,
    required Widget this.child,
    super.key,
  }) : desktopPadding = tabletPadding ?? const EdgeInsets.symmetric(horizontal: 10, vertical: 30),
       children = null,
       itemCount = null,
       itemBuilder = null;

  const ResponsiveListView({
    this.maxWidth,
    this.controller,
    required this.padding,
    EdgeInsets? tabletPadding,
    required List<Widget> this.children,
    super.key,
  }) : desktopPadding = tabletPadding ?? const EdgeInsets.symmetric(horizontal: 10, vertical: 30),
       child = null,
       itemCount = null,
       itemBuilder = null;

  const ResponsiveListView.builder({
    this.maxWidth,
    this.controller,
    required this.padding,
    EdgeInsets? tabletPadding,
    required int this.itemCount,
    required IndexedWidgetBuilder this.itemBuilder,
    super.key,
  }) : desktopPadding = tabletPadding ?? const EdgeInsets.symmetric(horizontal: 10, vertical: 30),
       children = null,
       child = null;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final resolvedMaxWidth = maxWidth ?? maxWidthFor(constraints.maxWidth);
        return _buildContent(context, resolvedMaxWidth);
      },
    );
  }

  Widget _buildContent(BuildContext context, double resolvedMaxWidth) {
    if (itemBuilder != null) {
      return Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: resolvedMaxWidth),
          child: ResponsiveBuilder(
            builder: (sizingInformation) {
              final resolvedPadding = sizingInformation.isTabletOrDesktop ? desktopPadding : padding;
              return ListView.builder(
                controller: controller,
                padding: resolvedPadding.copyWith(
                  bottom: resolvedPadding.bottom + getNavBarPadding(context),
                ),
                itemCount: itemCount!,
                itemBuilder: itemBuilder!,
              );
            },
          ),
        ),
      );
    } else if (children != null) {
      return SingleChildScrollView(
        controller: controller,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: resolvedMaxWidth),
            child: ResponsiveBuilder(
              builder: (sizingInformation) {
                final bottom = sizingInformation.isTabletOrDesktop ? desktopPadding.bottom : padding.bottom;
                return Padding(
                  padding: (sizingInformation.isTabletOrDesktop ? desktopPadding : padding).copyWith(
                    bottom: bottom + getNavBarPadding(context),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children!,
                  ),
                );
              },
            ),
          ),
        ),
      );
    } else {
      return Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: resolvedMaxWidth),
          child: ResponsiveBuilder(
            builder: (sizingInformation) {
              return Padding(
                padding: sizingInformation.isTabletOrDesktop ? desktopPadding : padding,
                child: child!,
              );
            },
          ),
        ),
      );
    }
  }
}
