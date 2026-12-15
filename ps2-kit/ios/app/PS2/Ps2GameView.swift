// SPDX-License-Identifier: GPL-2.0-only
// A PS2 game on screen: Play!'s render view, the touch pad over it, a physical pad if one is connected, and the pause menu.

import GameController
import SwiftUI
import UIKit

struct Ps2GameView: View {
    let game: Ps2Game
    let onExit: () -> Void

    init(game: Ps2Game, onExit: @escaping () -> Void) {
        self.game = game
        self.onExit = onExit
    }

    @State private var bootError: String?
    @State private var menuOpen = false
    @State private var stateMessage: String?
    @State private var fps: Int = 0
    @State private var pad = Ps2GamepadInput()
    @AppStorage(Ps2Settings.padOpacityKey) private var padOpacity = 0.6
    @AppStorage(Ps2Settings.showFPSKey) private var showFPS = false

    private let fpsTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Ps2RenderContainer(game: game) { result, message in
                if result != .ok { bootError = Self.describe(result, message) }
            }
            .ignoresSafeArea()

            if !pad.connected {
                Ps2VirtualPad()
                    .opacity(padOpacity)
                    .allowsHitTesting(!menuOpen)
            }

            VStack {
                HStack {
                    Button {
                        openMenu()
                    } label: {
                        Image(systemName: "pause.circle.fill")
                            .font(.title)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    .accessibilityLabel("Pause")
                    Spacer()
                    if showFPS {
                        Text("\(fps) FPS")
                            .font(.caption.monospacedDigit())
                            .padding(6)
                            .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(.horizontal)
                Spacer()
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            EmulatorSession.shared.inputOwner = .game
            pad.onHome = { openMenu() }
            pad.start()
        }
        .onDisappear {
            pad.stop()
            Ps2Bridge.stop()
            EmulatorSession.shared.inputOwner = .menu
        }
        .onReceive(fpsTimer) { _ in fps = Int(Ps2Bridge.takeFrameCount()) }
        .confirmationDialog(game.title, isPresented: $menuOpen, titleVisibility: .visible) {
            Button("Resume") { Ps2Bridge.resume() }
            ForEach(1...3, id: \.self) { slot in
                Button("Save to Slot \(slot)") { save(slot) }
            }
            ForEach(1...3, id: \.self) { slot in
                if Ps2Bridge.hasState(slot: slot) {
                    Button("Load Slot \(slot)") { load(slot) }
                }
            }
            Button("Exit Game", role: .destructive) { exitGame() }
        }
        .alert("The game could not start", isPresented: Binding(get: { bootError != nil }, set: { if !$0 { bootError = nil } })) {
            Button("OK") { exitGame() }
        } message: {
            Text(bootError ?? "")
        }
        .alert(stateMessage ?? "", isPresented: Binding(get: { stateMessage != nil }, set: { if !$0 { stateMessage = nil } })) {
            Button("OK") { Ps2Bridge.resume() }
        }
    }

    private func openMenu() {
        guard !menuOpen else { return }
        Ps2Bridge.pause()
        menuOpen = true
    }

    private func save(_ slot: Int) {
        stateMessage = Ps2Bridge.saveState(slot: slot)
            ? String(localized: "Saved to slot \(slot).")
            : String(localized: "The state could not be saved.")
    }

    private func load(_ slot: Int) {
        if Ps2Bridge.loadState(slot: slot) {
            Ps2Bridge.resume()
        } else {
            stateMessage = String(localized: "The state in slot \(slot) could not be loaded.")
        }
    }

    private func exitGame() {
        Ps2Bridge.stop()
        onExit()
    }

    static func describe(_ result: Ps2BootResult, _ message: String?) -> String {
        switch result {
        case .alreadyRunning: return String(localized: "Another PS2 game is still running.")
        case .fileMissing: return String(localized: "The file is no longer there. Pull down on the PS2 library to refresh it.")
        case .notBootable: return String(localized: "This is not a PS2 disc image that Play! can start.")
        case .noRenderer: return String(localized: "The chosen renderer is not in this build. Pick OpenGL ES in PS2 settings.")
        default:
            if let message, !message.isEmpty { return message }
            return String(localized: "Play! stopped while starting the game.")
        }
    }
}

/// Owns the render view, and boots once the view has its final size, because Play!'s renderers read the size when they start.
private struct Ps2RenderContainer: UIViewControllerRepresentable {
    let game: Ps2Game
    let onBoot: (Ps2BootResult, String?) -> Void

    func makeUIViewController(context: Context) -> Ps2RenderController {
        Ps2RenderController(path: game.path, onBoot: onBoot)
    }

    func updateUIViewController(_ controller: Ps2RenderController, context: Context) {}
}

final class Ps2RenderController: UIViewController {
    private let path: String
    private let onBoot: (Ps2BootResult, String?) -> Void
    private var renderView: Ps2RenderView?
    private var booted = false
    private var observers: [NSObjectProtocol] = []
    private var pausedForBackground = false

    init(path: String, onBoot: @escaping (Ps2BootResult, String?) -> Void) {
        self.path = path
        self.onBoot = onBoot
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let render = Ps2RenderView.make(renderer: Ps2Settings.renderer)
        render.frame = view.bounds
        render.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(render)
        renderView = render

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.booted, !Ps2Bridge.isPaused() else { return }
            self.pausedForBackground = true
            Ps2Bridge.pause()
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.pausedForBackground else { return }
            self.pausedForBackground = false
            Ps2Bridge.resume()
        })
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !booted, let renderView, view.window != nil,
              renderView.bounds.width > 0, renderView.bounds.height > 0 else { return }
        booted = true
        // Let the layer pick up its drawable size before Play! creates its framebuffer.
        DispatchQueue.main.async { [weak self] in
            guard let self, let renderView = self.renderView else { return }
            var message: NSString?
            let result = Ps2Bridge.boot(path: self.path, view: renderView,
                                        audio: UserDefaults.standard.object(forKey: Ps2Settings.audioKey) as? Bool ?? true,
                                        error: &message)
            self.onBoot(result, message as String?)
        }
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }
}

/// A physical pad drives the PS2 pad while a game is on screen; its home or menu button opens the pause menu.
@MainActor @Observable final class Ps2GamepadInput {
    private(set) var connected = false
    @ObservationIgnored var onHome: (() -> Void)?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var controller: GCController?
    @ObservationIgnored private var previousHandler: GCExtendedGamepadValueChangedHandler?

    func start() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.attach() }
        })
        observers.append(center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.attach() }
        })
        attach()
    }

    func stop() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        detach()
    }

    private func detach() {
        if let gamepad = controller?.extendedGamepad {
            gamepad.valueChangedHandler = previousHandler
            gamepad.buttonHome?.pressedChangedHandler = nil
        }
        controller = nil
        previousHandler = nil
        connected = false
    }

    private func attach() {
        detach()
        guard let next = GCController.controllers().first(where: { $0.extendedGamepad != nil }),
              let gamepad = next.extendedGamepad else { return }
        controller = next
        connected = true
        previousHandler = gamepad.valueChangedHandler
        gamepad.valueChangedHandler = { gamepad, _ in Self.apply(gamepad) }
        gamepad.buttonHome?.pressedChangedHandler = { [weak self] _, _, pressed in
            if pressed { MainActor.assumeIsolated { self?.onHome?() } }
        }
    }

    /// Sends the whole pad each time, which keeps buttons from sticking when an event is missed.
    private nonisolated static func apply(_ g: GCExtendedGamepad) {
        Ps2Bridge.setButton(.cross, pressed: g.buttonA.isPressed)
        Ps2Bridge.setButton(.circle, pressed: g.buttonB.isPressed)
        Ps2Bridge.setButton(.square, pressed: g.buttonX.isPressed)
        Ps2Bridge.setButton(.triangle, pressed: g.buttonY.isPressed)
        Ps2Bridge.setButton(.l1, pressed: g.leftShoulder.isPressed)
        Ps2Bridge.setButton(.r1, pressed: g.rightShoulder.isPressed)
        Ps2Bridge.setButton(.l2, pressed: g.leftTrigger.isPressed)
        Ps2Bridge.setButton(.r2, pressed: g.rightTrigger.isPressed)
        Ps2Bridge.setButton(.l3, pressed: g.leftThumbstickButton?.isPressed ?? false)
        Ps2Bridge.setButton(.r3, pressed: g.rightThumbstickButton?.isPressed ?? false)
        Ps2Bridge.setButton(.up, pressed: g.dpad.up.isPressed)
        Ps2Bridge.setButton(.down, pressed: g.dpad.down.isPressed)
        Ps2Bridge.setButton(.left, pressed: g.dpad.left.isPressed)
        Ps2Bridge.setButton(.right, pressed: g.dpad.right.isPressed)
        Ps2Bridge.setButton(.start, pressed: g.buttonMenu.isPressed)
        Ps2Bridge.setButton(.select, pressed: g.buttonOptions?.isPressed ?? false)
        // GameController's y is up-positive; the PS2's is down-positive.
        Ps2Bridge.setAxis(.leftX, value: g.leftThumbstick.xAxis.value)
        Ps2Bridge.setAxis(.leftY, value: -g.leftThumbstick.yAxis.value)
        Ps2Bridge.setAxis(.rightX, value: g.rightThumbstick.xAxis.value)
        Ps2Bridge.setAxis(.rightY, value: -g.rightThumbstick.yAxis.value)
    }
}
