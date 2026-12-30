# Third-party notices

## Encore-Lite

Encore Lite IPA is an independent adaptation of [px86-dev/Encore-Lite 0.6.5](https://github.com/px86-dev/Encore-Lite/tree/a2d14927b7fc2533a0df6acf0b16a5bcf4e7e9c0). It uses upstream system definitions and standalone export helpers in [Native/Official](Native/Official/) and adapts the C++ patcher in [Native/Core](Native/Core/) for in-app file processing. See the [upstream manifest](Native/Upstream.json), [implementation notes](docs/development.md) and [GNU GPL v3](LICENSE).

The separate Encore-Lite package supplies the compatibility libraries and configuration files used at build time. The deb and its extracted binaries are excluded from this source repository. System symbols are read directly from the running device. For the component sources and notices, see the [upstream notices](https://github.com/px86-dev/Encore-Lite/blob/a2d14927b7fc2533a0df6acf0b16a5bcf4e7e9c0/THIRD_PARTY_NOTICES.md). The associated [Swift license and Runtime Library Exception](docs/licenses/swift.txt) and [Opus license](docs/licenses/opus.txt) are included here.

## ZIPFoundation

The Theos build uses an archived copy of the Swift source files from [ZIPFoundation 0.9.19](https://github.com/weichsel/ZIPFoundation/tree/0.9.19). The Xcode project resolves the same version through Swift Package Manager. Both builds include the [MIT license](Tools/Theos/Resources/ZIPFoundation-LICENSE.txt).
