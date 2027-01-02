import Foundation

enum OnboardingPermissionStatus {
  case notDetermined
  case authorized
  case denied

  var badgeText: String {
    switch self {
    case .notDetermined:
      String(localized: "onboarding.status.notDetermined")
    case .authorized:
      String(localized: "onboarding.status.authorized")
    case .denied:
      String(localized: "onboarding.status.denied")
    }
  }

  var actionTitle: String {
    switch self {
    case .notDetermined:
      String(localized: "onboarding.button.requestPermission")
    case .authorized:
      String(localized: "onboarding.button.opened")
    case .denied:
      String(localized: "onboarding.button.openSettings")
    }
  }
}
