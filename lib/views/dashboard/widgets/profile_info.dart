import 'dart:async';
import 'dart:math' as math;

import 'package:bett_box/common/common.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/providers/providers.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/views/proxies/card.dart';
import 'package:bett_box/views/proxies/common.dart';
import 'package:bett_box/views/proxies/providers.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import 'package:material_ui/material_ui.dart';

import 'tile.dart';

part 'profile_info/usage.dart';
part 'profile_info/sheets.dart';

const List<double> _emptySegments = [0];

extension on Profile {
  bool get canRefresh =>
      type != ProfileType.file || providerSubscriptions.isNotEmpty;
}

Future<void> _updateProfile(Profile profile) async {
  final appController = globalState.appController;
  try {
    appController.setProfile(profile.copyWith(isUpdating: true));
    await appController.updateProfile(profile, applyUnchanged: false);
  } on Object catch (e) {
    appController.setProfile(profile.copyWith(isUpdating: false));
    unawaited(
      globalState.showMessage(
        title: appLocalizations.tip,
        message: TextSpan(
          text: '${profile.label ?? profile.id}: ${e.formatError}',
        ),
        cancelable: false,
      ),
    );
  }
}

Future<void> refreshProfileSubscription(
  BuildContext context,
  WidgetRef ref,
  Profile profile,
) async {
  if (profile.type == ProfileType.bundle) {
    final appController = globalState.appController;
    await appController.safeRun(
      () => appController.generateBundle(profile.id, refresh: true),
      silence: false,
    );
    return;
  }
  if (profile.providerSubscriptions.isNotEmpty) {
    await updateExternalProviders(ref, context, type: 'Proxy');
  }
  if (profile.type != ProfileType.url || !context.mounted) return;
  await _updateProfile(ref.read(currentProfileProvider) ?? profile);
}

void showProfileSwitchSheet(BuildContext context) {
  showSheet(
    context: context,
    builder: (_, type) => AdaptiveSheetScaffold(
      type: type,
      title: appLocalizations.profiles,
      actions: [
        IconButton(
          tooltip: appLocalizations.profiles,
          onPressed: () => globalState.appController.toProfiles(),
          icon: const AppIcon(Icons.open_in_new),
        ),
      ],
      body: const _ProfileSwitchList(),
    ),
  );
}

void showGroupProxySheet(BuildContext context, String groupName) {
  showSheet(
    context: context,
    builder: (_, type) => _GroupProxySheet(type: type, groupName: groupName),
  );
}

class ProfileInfo extends ConsumerWidget {
  final DashboardTileSize? size;

  const ProfileInfo({super.key, this.size});

  Widget _buildEmpty(BuildContext context, DashboardTileSize size) {
    return DashboardTileCard(
      size: size,
      info: Info(
        label: appLocalizations.profile,
        iconData: Icons.description_outlined,
      ),
      mark: DashboardDecor.icon(context, Icons.description_outlined, 80),
      markAngle: -0.2,
      onPressed: () => globalState.appController.toProfiles(),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
        child: Align(
          alignment: Alignment.bottomLeft,
          child: Text(
            appLocalizations.nullProfileDesc,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: context.textTheme.labelMedium?.copyWith(
              color: context.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildExpireText(
    BuildContext context,
    Profile profile,
    ProfileUsage? usage, {
    TextStyle? style,
    String? text,
  }) {
    final displayText = text ?? profile.usageExpireText(usage);
    if (displayText == null) return const SizedBox.shrink();
    final baseStyle = style ?? context.textTheme.labelSmall;
    return Text(
      displayText,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: baseStyle?.copyWith(
        color: usage?.isExpired == true
            ? context.colorScheme.error
            : context.colorScheme.onSurfaceVariant,
      ),
    );
  }

  List<Widget> _buildActions(Profile profile) => [
    if (profile.canRefresh) _RefreshButton(profile: profile),
  ];

  Widget _buildName(BuildContext context, Profile profile, TextStyle? style) {
    return _TapArea(
      onTap: () => showProfileSwitchSheet(context),
      child: _ProfileName(name: profile.label ?? profile.id, style: style),
    );
  }

  Widget _buildWide(BuildContext context, Profile profile) {
    final usage = ProfileUsage.of(profile);
    final expireText = profile.usageExpireDaysText(usage);
    final colorScheme = context.colorScheme;
    final topRowStyle = context.textTheme.labelMedium?.copyWith(
      color: colorScheme.onSurfaceVariant,
      height: 1.2,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return SizedBox(
      height: getWidgetHeight(context, 1),
      child: CommonCard(
        padding: EdgeInsets.zero,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16.ap, 10.ap, 10.ap, 10.ap),
          child: Column(
            children: [
              LayoutBuilder(
                builder: (_, constraints) => Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          AppIcon(
                            Icons.description_outlined,
                            size: 18,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: _buildName(context, profile, topRowStyle),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth * 0.45,
                      ),
                      child: _RemainingTraffic(
                        profile: profile,
                        style: topRowStyle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          if (expireText != null)
                            Flexible(
                              child: _buildExpireText(
                                context,
                                profile,
                                usage,
                                style: topRowStyle,
                                text: expireText,
                              ),
                            ),
                          if (expireText != null && profile.canRefresh)
                            const SizedBox(width: 4),
                          ..._buildActions(profile),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              const _CurrentNodes(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLarge(BuildContext context, Profile profile) {
    final usage = ProfileUsage.of(profile);
    final ratio = usage?.ratio;
    final segments = usage?.segments ?? _emptySegments;
    final colorScheme = context.colorScheme;
    final small = context.textTheme.labelSmall?.copyWith(
      color: colorScheme.onSurfaceVariant,
    );
    final subtitle = [
      ?profile.lastUpdateDate?.lastUpdateTimeDesc,
      ?profile.usageExpireText(usage),
    ].join(' · ');
    return DashboardTileCard(
      size: DashboardTileSize.large,
      info: Info(
        label: appLocalizations.profile,
        iconData: Icons.description_outlined,
      ),
      mark: DashboardDecor.icon(context, Icons.description_outlined, 80),
      markAngle: -0.2,
      actions: _buildActions(profile),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildName(
              context,
              profile,
              context.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            if (usage?.isMulti != true && subtitle.isNotEmpty)
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: usage?.isExpired == true
                    ? small?.copyWith(color: colorScheme.error)
                    : small,
              ),
            const Spacer(),
            if (usage == null)
              Text(
                appLocalizations.noUsageData,
                style: context.textTheme.labelMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              )
            else
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    TrafficValue(value: usage.used).show,
                    style: context.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      height: 1,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Expanded(
                    child: Text(
                      '  / ${usage.totalText}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.textTheme.labelMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (ratio != null)
                    Text(
                      '${(ratio * 100).round()}%',
                      style: context.textTheme.labelMedium?.copyWith(
                        color: colorScheme.primary,
                      ),
                    ),
                ],
              ),
            if (segments.isNotEmpty) ...[
              const SizedBox(height: 6),
              _SegmentBar(segments: segments, height: 5),
            ],
            if (usage != null && usage.isMulti) ...[
              const SizedBox(height: 4),
              Text(
                usage.breakdown,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: small,
              ),
            ],
            const SizedBox(height: 10),
            const _CurrentNode(style: _NodeStyle.grouped),
          ],
        ),
      ),
    );
  }

  Widget _buildTall(BuildContext context, Profile profile) {
    final usage = ProfileUsage.of(profile);
    final ratio = usage?.ratio;
    final colorScheme = context.colorScheme;
    return DashboardTileCard(
      size: DashboardTileSize.tall,
      info: Info(
        label: appLocalizations.profile,
        iconData: Icons.description_outlined,
      ),
      mark: DashboardDecor.icon(context, Icons.description_outlined, 80),
      markAngle: -0.2,
      actions: _buildActions(profile),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildName(
              context,
              profile,
              context.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            _buildExpireText(context, profile, usage),
            const Spacer(),
            Row(
              children: [
                SizedBox.square(
                  dimension: 44,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox.expand(
                        child: _UsageRing(segments: usage?.segments ?? []),
                      ),
                      Text(
                        ratio == null ? '—' : '${(ratio * 100).round()}%',
                        style: context.textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: usage == null
                      ? Text(
                          appLocalizations.noUsageData,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              TrafficValue(value: usage.used).show,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              '/ ${usage.totalText}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.textTheme.labelSmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                ),
              ],
            ),
            const Spacer(),
            const _CurrentNode(style: _NodeStyle.plain),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final size = this.size ?? DashboardTileSize.wide;
    final profile = ref.watch(currentProfileProvider);
    if (profile == null) return _buildEmpty(context, size);
    return switch (size) {
      DashboardTileSize.large => _buildLarge(context, profile),
      DashboardTileSize.tall => _buildTall(context, profile),
      _ => _buildWide(context, profile),
    };
  }
}

class _TapArea extends StatelessWidget {
  final VoidCallback? onTap;
  final Widget child;

  const _TapArea({required this.onTap, required this.child});

  @override
  Widget build(BuildContext context) {
    if (onTap == null) return child;
    return Transform.translate(
      offset: const Offset(-6, 0),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _ProfileName extends StatelessWidget {
  final String name;
  final TextStyle? style;

  const _ProfileName({required this.name, this.style});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Flexible(
          child: EmojiText(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
        const SizedBox(width: 4),
        AppIcon(
          Icons.expand_more,
          size: 16,
          color: context.colorScheme.onSurfaceVariant,
        ),
      ],
    );
  }
}

class _RefreshButton extends ConsumerWidget {
  final Profile profile;

  const _RefreshButton({required this.profile});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = context.colorScheme;
    final isProviderUpdating = ref.watch(
      providersProvider.select(
        (providers) =>
            providers.any((item) => item.type == 'Proxy' && item.isUpdating),
      ),
    );
    return SizedBox.square(
      dimension: 24,
      child: profile.isUpdating || isProviderUpdating
          ? Padding(
              padding: const EdgeInsets.all(4),
              child: SyncedLoading(
                size: 16,
                child: SpinKitFadingCircle(
                  color: colorScheme.primary,
                  size: 16,
                ),
              ),
            )
          : IconButton(
              padding: EdgeInsets.zero,
              tooltip: appLocalizations.update,
              onPressed: () =>
                  refreshProfileSubscription(context, ref, profile),
              icon: AppIcon(
                Icons.sync,
                size: 16.ap,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
    );
  }
}

List<SubscriptionInfo> _remainingSubscriptions(Profile profile) {
  final result = <SubscriptionInfo>[];
  final seen = <SubscriptionInfo>{};
  final main = profile.subscriptionInfo;
  if (main != null && main.hasUsage && seen.add(main)) {
    result.add(main);
  }
  for (final info in profile.providerSubscriptions.values) {
    if (info.hasUsage && seen.add(info)) {
      result.add(info);
    }
  }
  return result;
}

String _formatRemaining(SubscriptionInfo info) {
  if (info.total <= 0) return '∞';
  final remaining = math.max(info.total - (info.upload + info.download), 0);
  return TrafficValue(value: remaining).show;
}

class _RemainingTraffic extends StatelessWidget {
  final Profile profile;
  final TextStyle? style;

  const _RemainingTraffic({required this.profile, required this.style});

  @override
  Widget build(BuildContext context) {
    final items = _remainingSubscriptions(profile).take(2).toList();
    if (items.isEmpty) {
      return Text(
        appLocalizations.noUsageData,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    if (items.length < 2) {
      return Text(
        _formatRemaining(items.first),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Flexible(
          child: Text(
            _formatRemaining(items[0]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
        Container(
          width: 1,
          height: 12,
          margin: const EdgeInsets.symmetric(horizontal: 8),
          color: context.colorScheme.outlineVariant,
        ),
        Flexible(
          child: Text(
            _formatRemaining(items[1]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
      ],
    );
  }
}

enum _NodeStyle { widePill, grouped, plain }

class _CurrentNodes extends ConsumerWidget {
  const _CurrentNodes();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDirect = ref.watch(
      patchClashConfigProvider.select((state) => state.mode == Mode.direct),
    );
    if (isDirect) {
      return SizedBox(
        width: double.infinity,
        child: _NodeLabel(
          style: _NodeStyle.widePill,
          nodeName: appLocalizations.direct,
        ),
      );
    }
    final (first, second) = ref.watch(
      visibleGroupsStateProvider.select((state) {
        final groups = state.value;
        return (
          groups.isNotEmpty ? groups[0].name : null,
          groups.length > 1 ? groups[1].name : null,
        );
      }),
    );
    if (first == null) return const SizedBox.shrink();
    return Row(
      children: [
        Expanded(
          child: _GroupNode(style: _NodeStyle.widePill, groupName: first),
        ),
        if (second != null) ...[
          const SizedBox(width: 8),
          Expanded(
            child: _GroupNode(style: _NodeStyle.widePill, groupName: second),
          ),
        ],
      ],
    );
  }
}

class _CurrentNode extends ConsumerWidget {
  final _NodeStyle style;

  const _CurrentNode({required this.style});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDirect = ref.watch(
      patchClashConfigProvider.select((state) => state.mode == Mode.direct),
    );
    final groupName = ref.watch(currentMainGroupNameProvider);
    if (isDirect) {
      return _NodeLabel(style: style, nodeName: appLocalizations.direct);
    }
    if (groupName == null) return const SizedBox.shrink();
    return _GroupNode(style: style, groupName: groupName);
  }
}

class _GroupNode extends ConsumerWidget {
  final _NodeStyle style;
  final String groupName;

  const _GroupNode({required this.style, required this.groupName});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nodeName = ref.watch(
      getProxyCardStateProvider(groupName).select((state) => state.proxyName),
    );
    final delay = ref.watch(getDelayProvider(proxyName: groupName));
    return _NodeLabel(
      style: style,
      nodeName: nodeName,
      delay: delay,
      onTap: () => showGroupProxySheet(context, groupName),
    );
  }
}

class _NodeLabel extends StatelessWidget {
  final _NodeStyle style;
  final String nodeName;
  final int? delay;
  final VoidCallback? onTap;

  const _NodeLabel({
    required this.style,
    required this.nodeName,
    this.delay,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final delay = this.delay;
    final isPlain = style == _NodeStyle.plain;
    final row = Row(
      mainAxisSize: MainAxisSize.max,
      children: [
        if (style == _NodeStyle.grouped) ...[
          Text(
            appLocalizations.currentSelection,
            style: context.textTheme.labelSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          AppIcon(
            Icons.chevron_right,
            size: 14,
            color: colorScheme.onSurfaceVariant,
          ),
        ],
        Flexible(
          fit: style == _NodeStyle.grouped ? FlexFit.loose : FlexFit.tight,
          child: EmojiText(
            nodeName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.textTheme.labelMedium?.copyWith(
              fontWeight: isPlain ? null : FontWeight.w600,
            ),
          ),
        ),
        if (delay != null) ...[
          const SizedBox(width: 8),
          Text(
            delay > 0 ? '$delay ms' : 'Timeout',
            style: context.textTheme.labelSmall?.copyWith(
              color: utils.getDelayColor(delay),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );
    if (isPlain) return _TapArea(onTap: onTap, child: row);
    final radius = BorderRadius.circular(10);
    return Material(
      color: colorScheme.primary.withValues(alpha: 0.08),
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: row,
        ),
      ),
    );
  }
}
