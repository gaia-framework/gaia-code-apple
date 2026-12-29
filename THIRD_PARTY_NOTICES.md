# Third-party components

The [MIT license](LICENSE) covers GAIA Code's own source. Dependencies retain
their respective licenses and attribution requirements.

The [Xcode project](GaiaCode.xcodeproj/project.pbxproj) resolves GaiaSDK and
GaiaCodeReview from the [GAIA Swift package](https://github.com/gaia-framework/gaia-ios)
at the [pinned revision](SDK_REVISION). Both GAIA libraries use the MIT license.
The welcome screen uses the unmodified GAIA mark from the same revision of
the GAIA Swift package repository. Its [MIT license](LICENSE) and copyright
notice match this project's license.

Apple platform frameworks are supplied by the operating system.

When adding a package, binary or resource, check the license at the revision
being distributed. Include any required copyright, license and notice files
in the relevant [app or installer](docs/RELEASES.md).
