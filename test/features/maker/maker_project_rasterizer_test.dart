import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/compiler/maker_project_rasterizer.dart';

void main() {
  test('basic IR accepts only background plus dynamic 24-hour time', () {
    final p = WatchfaceProject.create(profile: MakerDeviceProfiles.band9);
    expect(() => MakerProjectRasterizer.validate(p), throwsFormatException);
    final basic = p.copyWith(
      components: p.components
          .where((c) => c.type != MakerComponentType.date)
          .toList(),
    );
    expect(
      MakerProjectRasterizer.validate(basic).type,
      MakerComponentType.time,
    );
    final time = basic.components.firstWhere(
      (c) => c.type == MakerComponentType.time,
    );
    expect(
      () => MakerProjectRasterizer.validate(
        basic.updateComponent(time.copyWith(format: 'hh:mm')),
      ),
      throwsFormatException,
    );
  });
  test('unknown devices cannot inherit validated capability', () {
    final p = WatchfaceProject.create(
      profile: MakerDeviceProfile.custom(
        id: 'future',
        name: 'Future',
        width: 192,
        height: 490,
      ),
    );
    expect(() => MakerProjectRasterizer.validate(p), throwsFormatException);
  });
}
