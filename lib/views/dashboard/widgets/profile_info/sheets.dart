part of '../profile_info.dart';

class _GroupProxySheet extends ConsumerStatefulWidget {
  final SheetType type;
  final String groupName;

  const _GroupProxySheet({required this.type, required this.groupName});

  @override
  ConsumerState<_GroupProxySheet> createState() => _GroupProxySheetState();
}

class _GroupProxySheetState extends ConsumerState<_GroupProxySheet>
    with TickerProviderStateMixin {
  TabController? _tabController;
  List<String> _groupNames = const [];
  final ValueNotifier<String?> _activeGroupName = ValueNotifier(null);
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      visibleGroupsStateProvider.select((state) => state.value),
      (_, next) => _syncGroups(next),
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    _tabController?.removeListener(_handleTabChanged);
    _tabController?.dispose();
    _activeGroupName.dispose();
    super.dispose();
  }

  void _syncGroups(List<Group> groups) {
    final names = [for (final group in groups) group.name];
    if (_initialized && listEquals(names, _groupNames)) return;
    final preferred = _initialized
        ? _activeGroupName.value ?? widget.groupName
        : widget.groupName;
    _initialized = true;
    _groupNames = names;

    final oldController = _tabController;
    oldController?.removeListener(_handleTabChanged);
    if (names.isEmpty) {
      _tabController = null;
      _activeGroupName.value = null;
    } else {
      final index = names.indexOf(preferred);
      final initialIndex = index >= 0 ? index : 0;
      _tabController = TabController(
        length: names.length,
        initialIndex: initialIndex,
        vsync: this,
      )..addListener(_handleTabChanged);
      _activeGroupName.value = names[initialIndex];
    }
    if (oldController != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => oldController.dispose(),
      );
    }
  }

  void _handleTabChanged() {
    final controller = _tabController;
    if (controller == null || controller.length == 0) return;
    final index = controller.index;
    if (index < 0 || index >= _groupNames.length) return;
    final name = _groupNames[index];
    if (_activeGroupName.value != name) {
      _activeGroupName.value = name;
    }
  }

  void _testActiveGroup() {
    final activeName = _activeGroupName.value;
    if (activeName == null) return;
    final group = globalState.appController.getCurrentGroups().getGroup(
      activeName,
    );
    if (group == null) return;
    unawaited(
      delayTest(group.all, testUrl: group.testUrl, groupName: group.name),
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = ref.watch(
      visibleGroupsStateProvider.select((state) => state.value),
    );
    final (cardType, layout) = ref.watch(
      proxiesStyleSettingProvider.select(
        (state) => (state.cardType, state.layout),
      ),
    );
    final controller = _tabController;
    final hasValidController =
        controller != null && controller.length == groups.length;
    final hasMultipleGroups = groups.length > 1 && hasValidController;
    final title = groups.length == 1
        ? groups.first.name
        : appLocalizations.proxies;

    return AdaptiveSheetScaffold(
      type: widget.type,
      title: title,
      actions: [
        if (groups.isNotEmpty)
          AnimatedBuilder(
            animation: Listenable.merge([
              delayTestCoordinator,
              _activeGroupName,
            ]),
            builder: (_, _) {
              final hasActiveGroup = _activeGroupName.value != null;
              return IconButton(
                tooltip: appLocalizations.startTest,
                onPressed: !hasActiveGroup || delayTestCoordinator.isTesting
                    ? null
                    : _testActiveGroup,
                icon: const AppIcon(Icons.network_ping),
              );
            },
          ),
      ],
      body: groups.isEmpty || !hasValidController
          ? const SizedBox.shrink()
          : !hasMultipleGroups
          ? _GroupProxyGrid(
              group: groups.first,
              cardType: cardType,
              layout: layout,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: GroupTabBar(
                    controller: controller,
                    labels: [for (final group in groups) group.name],
                    expandable: true,
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    controller: controller,
                    children: [
                      for (final group in groups)
                        KeepScope(
                          keep: true,
                          child: _GroupProxyGrid(
                            key: ValueKey(group.name),
                            group: group,
                            cardType: cardType,
                            layout: layout,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class _GroupProxyGrid extends ConsumerWidget {
  final Group group;
  final ProxyCardType cardType;
  final ProxiesLayout layout;

  const _GroupProxyGrid({
    super.key,
    required this.group,
    required this.cardType,
    required this.layout,
  });

  List<String>? _buildUniqueKeysIfNeeded(List<Proxy> items) {
    final seen = <String>{};
    var hasDuplicates = false;
    for (final item in items) {
      if (!seen.add(item.name)) {
        hasDuplicates = true;
        break;
      }
    }
    if (!hasDuplicates) return null;
    final counts = <String, int>{};
    return [
      for (final item in items)
        () {
          final count = counts[item.name] ?? 0;
          counts[item.name] = count + 1;
          return count == 0 ? item.name : '${item.name}#$count';
        }(),
    ];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final proxies =
        ref.watch(sortedGroupProxiesProvider('', group.name)) ?? const <Proxy>[];
    final uniqueKeys = _buildUniqueKeysIfNeeded(proxies);
    return LayoutBuilder(
      builder: (_, constraints) => GridView.builder(
        padding: EdgeInsets.fromLTRB(
          16,
          4,
          16,
          16 + MediaQuery.paddingOf(context).bottom,
        ),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: math.max(
            1,
            utils.getProxiesColumns(constraints.maxWidth, layout),
          ),
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          mainAxisExtent: getItemHeight(cardType),
        ),
        itemCount: proxies.length,
        itemBuilder: (_, index) {
          final proxy = proxies[index];
          return ProxyCard(
            key: ValueKey(uniqueKeys?[index] ?? proxy.name),
            testUrl: group.testUrl,
            groupType: group.type,
            type: cardType,
            proxy: proxy,
            groupName: group.name,
          );
        },
      ),
    );
  }
}

class _ProfileSwitchList extends ConsumerWidget {
  const _ProfileSwitchList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profiles = ref.watch(profilesProvider);
    final currentProfileId = ref.watch(currentProfileIdProvider);
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(
        16,
        4,
        16,
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: profiles.length,
      itemBuilder: (_, index) {
        final profile = profiles[index];
        return _ProfileSwitchItem(
          key: ValueKey(profile.id),
          profile: profile,
          selected: profile.id == currentProfileId,
          onTap: () {
            if (profile.id != currentProfileId) {
              ref.read(currentProfileIdProvider.notifier).value = profile.id;
            }
            Navigator.of(context).pop();
          },
        );
      },
    );
  }
}

class _ProfileSwitchItem extends StatelessWidget {
  final Profile profile;
  final bool selected;
  final VoidCallback onTap;

  const _ProfileSwitchItem({
    super.key,
    required this.profile,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final usage = ProfileUsage.of(profile);
    final segments = usage?.segments ?? [];
    final subtitle = usage != null
        ? [usage.usageText, ?usage.expireText].join(' · ')
        : profile.type == ProfileType.file
        ? [
            appLocalizations.localFile,
            ?profile.lastUpdateDate?.lastUpdateTimeDesc,
          ].join(' · ')
        : appLocalizations.noUsageData;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected
            ? colorScheme.primary.withValues(alpha: 0.08)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Semantics(
            checked: selected,
            inMutuallyExclusiveGroup: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
              child: Row(
                children: [
                  AppIcon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.circle_outlined,
                    size: 21,
                    color: selected
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        EmojiText(
                          profile.label ?? profile.id,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.textTheme.labelSmall?.copyWith(
                            color: usage?.isExpired == true
                                ? colorScheme.error
                                : colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (segments.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          _SegmentBar(segments: segments, height: 3),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
