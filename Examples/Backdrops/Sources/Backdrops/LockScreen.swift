//
//  LockScreen.swift
//  Backdrops
//
//  The backdrop where it would end up: behind a lock screen's clock.
//
//  An ordinary view tree — the backdrop's `Shader`, text and shapes over it —
//  that `Studio` renders into a `RenderTexture`. Nothing here knows it is in
//  a texture: the shader takes its slot there as it would in a window, and
//  is composited under the clock into the texture's image.
//

import NucleantUI

@View
struct LockScreen {
    static let size = Size(width: 240, height: 150)

    let look: Look

    var body: some View {
        ZStack {
            Shader(SpirvFunction(spirv: auroraModule, input: look))

            VStack(spacing: 2) {
                Text("9:41")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundStyle(Color.white)
                Text("Thursday 3 December")
                    .font(.footnote)
                    .foregroundStyle(Color(white: 1, opacity: 0.8))
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    ForEach(0..<4, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 9)
                            .fill(Color(white: 1, opacity: 0.24))
                            .frame(width: 30, height: 30)
                    }
                }
            }
            .padding(14)
        }
    }
}
