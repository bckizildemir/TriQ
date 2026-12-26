import SwiftUI

#if DEBUG
/// The signed-out LoginView on fixture auth, so a wrong-password alert can be driven
/// without Firebase (#377).
struct UITestLoginRootView: View {
    @StateObject private var environment: AppEnvironment

    init() {
        _environment = StateObject(
            wrappedValue: .uiTest(
                storage: .harnessSuite(named: "UITestLoginRootView"),
                authModel: UITestAuthModelFactory.signedOut(),
                questionModel: QuestionModel(localQuestions: [])
            )
        )
    }

    var body: some View {
        LoginView()
            .appRoot(environment)
    }
}
#endif
