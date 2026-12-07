enum PaletteTabAction {
    static func destination(mode: PaletteMode, clipboardEnabled: Bool) -> PaletteMode {
        if mode == .launcher, clipboardEnabled { return .clipboard }
        return .launcher
    }
}
