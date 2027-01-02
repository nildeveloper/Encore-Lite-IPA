# Third-party notices

## Encore-Lite

Encore Lite IPA is an independent adaptation of [px86-dev/Encore-Lite 0.7.1](https://github.com/px86-dev/Encore-Lite/tree/0eba9f62c9b2c1d74a50001b4d1ec549ecf8c39c). It uses upstream system definitions and standalone export helpers in [Native/Official](Native/Official/) and adapts the C++ patcher in [Native/Core](Native/Core/) for in-app file processing. See the [upstream manifest](Native/Upstream.json), [implementation notes](docs/development.md) and [GNU GPL v3](LICENSE).

The separate Encore-Lite package supplies the compatibility libraries and configuration files used at build time. The deb and its extracted binaries are excluded from this source repository. System symbols are read directly from the running device. For the component sources and notices, see the [upstream notices](https://github.com/px86-dev/Encore-Lite/blob/0eba9f62c9b2c1d74a50001b4d1ec549ecf8c39c/THIRD_PARTY_NOTICES.md). The associated [Swift license and Runtime Library Exception](docs/licenses/swift.txt) and [Opus license](docs/licenses/opus.txt) are included here.

The iOS 15 edition also includes the upstream notices for [libavif](docs/licenses/libavif.txt) and [dav1d](docs/licenses/dav1d.txt).

## ZIPFoundation

The Theos build uses an archived copy of the Swift source files from [ZIPFoundation 0.9.19](https://github.com/weichsel/ZIPFoundation/tree/0.9.19). The Xcode project resolves the same version through Swift Package Manager. Both builds include the [MIT license](Tools/Theos/Resources/ZIPFoundation-LICENSE.txt).
