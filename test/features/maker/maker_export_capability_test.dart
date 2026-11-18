import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/compiler/maker_export_capability.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';

WatchfaceProject baseProject() => WatchfaceProject.create(
  profile: MakerDeviceProfiles.band9,
  template: MakerTemplate.blank,
);

void main() {
  test('background photos are checked by asset id while undo-only resources do not block', () {
    final base = baseProject();
    final asset = MakerAsset(
      id: 'source',
      path: 'assets/source.png',
      mimeType: 'image/png',
      bytes: 20,
      sha256: 'a' * 64,
      width: 200,
      height: 500,
    );
    final history = base.copyWith(assets: [asset]);
    expect(
      MakerExperimentalExportStatus.inspect(history, loadedImageIds: {}).ready,
      isTrue,
    );
    final active = history.updateComponent(
      history.components.first.copyWith(assetId: asset.id),
    );
    expect(
      MakerExperimentalExportStatus.inspect(active, loadedImageIds: {}).ready,
      isFalse,
    );
    expect(
      MakerExperimentalExportStatus.inspect(
        active,
        loadedImageIds: {active.components.first.id},
      ).ready,
      isFalse,
    );
    expect(
      MakerExperimentalExportStatus.inspect(
        active,
        loadedImageIds: {asset.id},
      ).ready,
      isTrue,
    );
  });
  test('basic known project is eligible for experimental research export', () {
    final status = MakerExperimentalExportStatus.inspect(
      baseProject(),
      loadedImageIds: const {},
    );
    expect(status.ready, isTrue);
    expect(status.reasons, isEmpty);
    expect(status.deviceInstallAvailable, isFalse);
  });

  test(
    'static text is supported; hidden components and missing photos block',
    () {
      final base = baseProject();
      final text = MakerComponent.create(
        type: MakerComponentType.text,
        profile: base.profile,
        layer: 2,
      );
      final withText = base.addComponent(text);
      final textStatus = MakerExperimentalExportStatus.inspect(
        withText,
        loadedImageIds: const {},
      );
      expect(textStatus.ready, isTrue);
      expect(textStatus.deviceInstallAvailable, isFalse);

      final hidden = base.updateComponent(
        base.components.first.copyWith(visible: false),
      );
      final hiddenStatus = MakerExperimentalExportStatus.inspect(
        hidden,
        loadedImageIds: const {},
      );
      expect(hiddenStatus.ready, isFalse);
      expect(hiddenStatus.reasons.join(), contains('隐藏'));

      final image = MakerComponent.create(
        type: MakerComponentType.image,
        profile: base.profile,
        layer: 2,
      ).copyWith(assetId: 'photo');
      final missing = base.addComponent(image);
      final missingStatus = MakerExperimentalExportStatus.inspect(
        missing,
        loadedImageIds: const {},
      );
      expect(missingStatus.ready, isFalse);
      expect(missingStatus.reasons.join(), contains('图片'));
    },
  );
}
