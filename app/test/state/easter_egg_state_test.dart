
import 'package:dsh_app/state/easter_egg_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('10-knock unlock sets callsign, chimney badge', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(easterEggProvider.notifier);
    await notifier.ready;

    final daytime = DateTime(2026, 12, 7, 14, 30);
    final result = notifier.unlockFromKnocks(now: daytime);
    expect(result.newlyUnlocked, isTrue);
    expect(result.newBadges, [EasterEggBadgeId.chimneyKnocker]);

    final state = container.read(easterEggProvider);
    expect(state.isUnlocked, isTrue);
    expect(state.callsign, hasLength(4));
    expect(state.unlockedBadgeWireIds, ['chimney_knocker']);


    // Persists cleanly across a fresh container (with deterministic daytime clock).
    await Future<void>.delayed(Duration.zero);
    final nextContainer = ProviderContainer(
      overrides: [easterEggClockProvider.overrideWithValue(() => daytime)],
    );
    addTearDown(nextContainer.dispose);
    await nextContainer.read(easterEggProvider.notifier).ready;
    final restored = nextContainer.read(easterEggProvider);
    expect(restored.isUnlocked, isTrue);
    expect(restored.callsign, state.callsign);
    expect(restored.unlockedBadgeWireIds, ['chimney_knocker']);
  });

  test('night watch window and pre-unlock chimneys.ai visit credit badges accurately', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(easterEggProvider.notifier);
    await notifier.ready;

    // Tapping chimneys.ai before finding the secret door remembers the visit without unlocking early.
    expect(notifier.markHorizonVisited(now: DateTime(2026, 12, 7, 1, 15)), isFalse);
    expect(container.read(easterEggProvider).isUnlocked, isFalse);

    // Unlocking during 00:00–04:59 lights chimney_knocker + night_watch + horizon_voyager together.
    final lateNight = DateTime(2026, 12, 7, 2, 10);
    final res = notifier.unlockFromKnocks(now: lateNight);
    expect(
      res.newBadges,
      containsAll([
        EasterEggBadgeId.chimneyKnocker,
        EasterEggBadgeId.nightWatch,
        EasterEggBadgeId.horizonVoyager,
      ]),
    );
  });

  test('corrupt persisted JSON falls back safely to locked empty state', () async {
    SharedPreferences.setMockInitialValues({easterEggStorageKey: '{not-valid-json'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(easterEggProvider.notifier).ready;
    expect(container.read(easterEggProvider).isUnlocked, isFalse);
    expect(container.read(easterEggProvider).unlockedCount, 0);
  });

  test('Workshop creator badge persists independently of the author badge', () async {
    final now = DateTime.utc(2026, 12, 10, 12, 0);
    final container = ProviderContainer(
      overrides: [easterEggClockProvider.overrideWithValue(() => now)],
    );
    addTearDown(container.dispose);
    final notifier = container.read(easterEggProvider.notifier);
    await notifier.ready;

    // Creator has never knocked 10 times and has not verified Star yet.
    notifier.recordWorkshopCreator();
    final state1 = container.read(easterEggProvider);
    expect(state1.hasBadge(EasterEggBadgeId.workshopCreator), isTrue);
    await Future<void>.delayed(Duration.zero);
    final restarted = ProviderContainer(
      overrides: [easterEggClockProvider.overrideWithValue(() => now)],
    );
    addTearDown(restarted.dispose);
    await restarted.read(easterEggProvider.notifier).ready;
    final restored = restarted.read(easterEggProvider);
    expect(restored.hasBadge(EasterEggBadgeId.workshopCreator), isTrue);
    expect(restored.unlockedBadgeWireIds, ['workshop_creator']);
  });
}
