import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../models/garden_agenda.dart';
import '../core/api.dart';
import '../core/garden_read.dart';
import '../widgets/connection_notice.dart';
import '../models/models.dart';
import '../models/weekly_history.dart';
import '../providers/auth_provider.dart';
import '../providers/plants_provider.dart';
import '../widgets/common.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final auth = ref.watch(authProvider);
    final plantsAsync = ref.watch(plantsProvider);
    final current = plantsAsync.value;
    final cached = current is GardenView<Plant> && current.stale
        ? current
        : null;
    Future<void> retry() async {
      try {
        await ref.read(plantsProvider.notifier).reload();
      } catch (_) {
        // AsyncError is already visible. A refresh failure is not an uncaught UI action.
      }
    }

    final userName = auth is AuthLoggedIn ? auth.user.name.trim() : '';
    // Never present an unverified, loading or stale schedule as actionable.
    final agenda =
        cached == null &&
            !plantsAsync.hasError &&
            !plantsAsync.isLoading &&
            current != null &&
            current.isNotEmpty
        ? GardenAgenda(current)
        : null;

    return Scaffold(
      floatingActionButton: agenda == null
          ? null
          : FloatingActionButton(
              backgroundColor: theme.colorScheme.primary,
              foregroundColor: theme.colorScheme.onPrimary,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              tooltip: 'Добавить растение',
              onPressed: () => context.push('/add-plant'),
              child: const Icon(Icons.add, size: 28),
            ),
      body: SafeArea(
        child: RefreshIndicator(
          color: theme.colorScheme.primary,
          onRefresh: retry,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        userName.isEmpty ? 'Ваш сад' : 'Привет, $userName!',
                        style: theme.textTheme.displayLarge?.copyWith(
                          fontSize: 32,
                          fontFamilyFallback: const [
                            'NotoSans',
                            'Noto Color Emoji',
                            'Apple Color Emoji',
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        cached != null
                            ? 'Последний доступный снимок сада.'
                            : plantsAsync.isLoading
                            ? 'Загружаем ваш сад…'
                            : plantsAsync.hasError
                            ? 'Сад пока недоступен.'
                            : (agenda == null
                                  ? 'Добавьте первое растение — начнём заботиться.'
                                  : agenda.actions > 0
                                  ? 'На сегодня есть задачи по уходу.'
                                  : 'Сегодня задач по расписанию нет.'),
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 24),
                      if (cached != null)
                        ConnectionNotice(
                          cached: true,
                          title: 'Сад без связи',
                          message:
                              'Данные на ${DateFormat('d MMM, HH:mm', 'ru').format(cached.checkedAt.toLocal())}. Обновите сад перед отметкой ухода.',
                          onRetry: retry,
                        )
                      else if (agenda != null)
                        _TasksCard(agenda: agenda),
                      const SizedBox(height: 30),
                      SectionHeader(
                        title: 'Мой сад',
                        action: plantsAsync.value?.isNotEmpty == true
                            ? '${plantsAsync.value!.length} раст.'
                            : null,
                      ),
                      const SizedBox(height: 12),
                    ],
                  ),
                ),
              ),
              plantsAsync.when(
                loading: () => SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: CircularProgressIndicator(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
                error: (e, _) => SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: ConnectionNotice(
                        title: 'Не удалось открыть сад',
                        message: apiErrorMessage(e),
                        onRetry: retry,
                      ),
                    ),
                  ),
                ),
                data: (plants) => plants.isEmpty && cached != null
                    ? const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: 20),
                          child: Text('При последней проверке сад был пуст.'),
                        ),
                      )
                    : plants.isEmpty
                    ? const SliverToBoxAdapter(child: _EmptyJungle())
                    : SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 100),
                        sliver: SliverGrid(
                          gridDelegate:
                              SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent:
                                    MediaQuery.sizeOf(context).width < 380 ||
                                        (plants.length == 1 &&
                                            MediaQuery.sizeOf(context).width <
                                                620) ||
                                        MediaQuery.textScalerOf(
                                              context,
                                            ).scale(1) >
                                            1.5
                                    ? 600
                                    : 260,
                                mainAxisSpacing: 16,
                                crossAxisSpacing: 16,
                                mainAxisExtent:
                                    318 +
                                    (MediaQuery.textScalerOf(
                                                  context,
                                                ).scale(14) -
                                                14)
                                            .clamp(0, 28) *
                                        5,
                              ),
                          delegate: SliverChildBuilderDelegate(
                            (context, i) => _PlantCard(plant: plants[i]),
                            childCount: plants.length,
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

class _TasksCard extends ConsumerStatefulWidget {
  const _TasksCard({required this.agenda});

  final GardenAgenda agenda;

  @override
  ConsumerState<_TasksCard> createState() => _TasksCardState();
}

class _TasksCardState extends ConsumerState<_TasksCard> {
  bool _watering = false;
  bool _expanded = false;
  CareGroup _selected = CareGroup.all;

  @override
  Widget build(BuildContext context) {
    final agenda = widget.agenda;
    final active = agenda.count(_selected) == 0 ? CareGroup.all : _selected;
    final all = agenda.plants(active);
    final shown = _expanded ? all : all.take(3);
    final thirsty = agenda.plants(CareGroup.water);
    final pending = agenda.plants(CareGroup.all);
    final theme = Theme.of(context);
    return SoftCard(
      color: theme.colorScheme.secondaryContainer,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  pending.isEmpty ? Icons.done : Icons.event_note_outlined,
                  color: theme.colorScheme.secondary,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ЗАДАЧИ НА СЕГОДНЯ',
                      style: theme.textTheme.labelSmall?.copyWith(
                        letterSpacing: 1.1,
                        color: theme.colorScheme.onSecondaryContainer,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      pending.isEmpty
                          ? 'Задач пока нет'
                          : '${pending.length} ${_plural(pending.length)} внимания',
                      style: theme.textTheme.titleLarge?.copyWith(fontSize: 21),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (pending.isNotEmpty &&
              CareGroup.values
                      .skip(1)
                      .where((g) => agenda.count(g) > 0)
                      .length >
                  1) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 2,
              children: [
                for (final g in CareGroup.values)
                  if (agenda.count(g) > 0)
                    ChoiceChip(
                      key: ValueKey('care-filter-${g.name}'),
                      label: Text('${g.title} · ${agenda.count(g)}'),
                      selected: active == g,
                      showCheckmark: false,
                      selectedColor: theme.colorScheme.primary,
                      backgroundColor: theme.colorScheme.surface,
                      labelStyle: theme.textTheme.labelLarge?.copyWith(
                        color: active == g
                            ? theme.colorScheme.onPrimary
                            : theme.colorScheme.onSurface,
                      ),
                      side: BorderSide(
                        color: active == g
                            ? theme.colorScheme.primary
                            : theme.colorScheme.outlineVariant,
                      ),
                      onSelected: (_) => setState(() {
                        _selected = g;
                        _expanded = false;
                      }),
                    ),
              ],
            ),
          ],
          for (final plant in shown)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                plant.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [
                  if (plant.needsWater) 'Полить',
                  if (plant.needsFertilizer) 'Подкормить',
                  if (plant.needsCheckup) 'Обновить фото',
                ].join(' · '),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/plant/${plant.id}'),
            ),
          if (all.length > 3)
            TextButton(
              key: const ValueKey('agenda-expand'),
              onPressed: () => setState(() => _expanded = !_expanded),
              child: Text(
                _expanded
                    ? 'Свернуть список'
                    : 'Показать ещё: ${all.length - 3}',
              ),
            ),
          if (thirsty.isNotEmpty &&
              (active == CareGroup.all || active == CareGroup.water))
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 46),
                padding: const EdgeInsets.symmetric(horizontal: 18),
              ),
              onPressed: _watering
                  ? null
                  : () async {
                      setState(() => _watering = true);
                      try {
                        final n = await ref
                            .read(plantsProvider.notifier)
                            .waterAll();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                n == 0
                                    ? 'Сейчас полив не требуется'
                                    : 'Полито растений: $n 💧',
                              ),
                            ),
                          );
                        }
                      } catch (error) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(apiErrorMessage(error))),
                          );
                        }
                      } finally {
                        if (mounted) setState(() => _watering = false);
                      }
                    },
              child: Text(
                _watering
                    ? 'Отмечаем…'
                    : (thirsty.length == 1
                          ? 'Отметить полив'
                          : 'Отметить полив · ${thirsty.length}'),
              ),
            ),
        ],
      ),
    );
  }

  String _plural(int n) {
    if (n % 10 == 1 && n % 100 != 11) return 'растение ждёт';
    if ([2, 3, 4].contains(n % 10) && ![12, 13, 14].contains(n % 100)) {
      return 'растения ждут';
    }
    return 'растений ждут';
  }
}

class _PlantCard extends StatelessWidget {
  const _PlantCard({required this.plant});

  final Plant plant;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SoftCard(
      padding: const EdgeInsets.all(10),
      onTap: () => context.push('/plant/${plant.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: PlantImage(
                    url: plant.photoUrl,
                    radius: 16,
                    width: double.infinity,
                  ),
                ),
                Positioned(
                  top: 8,
                  left: 8,
                  right: 8,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: StatusChip(
                      status: plant.hasHealthObservation
                          ? plant.healthStatus
                          : 'unchecked',
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(
            plant.name,
            style: theme.textTheme.titleMedium,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (plant.species.isNotEmpty)
            Text(
              plant.species,
              style: theme.textTheme.labelSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          Text(
            plant.location == 'outdoor' ? 'На улице' : 'В помещении',
            style: theme.textTheme.labelSmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (plant.healthTrend != null)
            Text(
              healthTrendLabel(plant.healthTrend),
              style: theme.textTheme.labelSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: plant.needsWater
                  ? theme.colorScheme.errorContainer
                  : theme.colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.water_drop_outlined,
                  size: 13,
                  color: plant.needsWater
                      ? theme.colorScheme.onErrorContainer
                      : theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    _wateredLabel(plant.lastWateredAt),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: plant.needsWater
                          ? theme.colorScheme.onErrorContainer
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _wateredLabel(DateTime? d) {
    if (d == null) return 'Полив ещё не отмечен';
    final days = localDayDistance(d, DateTime.now());
    if (days == 0) return 'Полит: сегодня';
    if (days == 1) return 'Полит: вчера';
    return 'Полит: ${DateFormat('d MMM', 'ru').format(d.toLocal())}';
  }
}

class _EmptyJungle extends StatelessWidget {
  const _EmptyJungle();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 40, 32, 120),
      child: Column(
        children: [
          Container(
            width: 120,
            height: 120,
            decoration: BoxDecoration(
              color: theme.colorScheme.secondaryContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.local_florist_outlined,
              size: 54,
              color: theme.colorScheme.onSecondaryContainer,
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'В саду пока пусто',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium,
          ),
          const SizedBox(height: 10),
          Text(
            'Добавьте растение, чтобы видеть здесь его расписание и историю ухода.',
            style: theme.textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('Добавить растение'),
            onPressed: () => context.push('/add-plant'),
          ),
        ],
      ),
    );
  }
}
