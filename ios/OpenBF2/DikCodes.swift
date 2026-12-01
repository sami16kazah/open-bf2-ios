import UIKit

/// DirectInput (DIK_*) physical scan codes expected by OpenBF2's NativeKeyboardDevice.
enum DIK {
    static let escape: UInt8     = 1
    static let key1: UInt8       = 2
    static let key2: UInt8       = 3
    static let key3: UInt8       = 4
    static let key4: UInt8       = 5
    static let key5: UInt8       = 6
    static let key6: UInt8       = 7
    static let key7: UInt8       = 8
    static let key8: UInt8       = 9
    static let key9: UInt8       = 10
    static let key0: UInt8       = 11
    static let minus: UInt8      = 12
    static let equals: UInt8     = 13
    static let backspace: UInt8  = 14
    static let tab: UInt8        = 15
    static let q: UInt8          = 16
    static let w: UInt8          = 17
    static let e: UInt8          = 18
    static let r: UInt8          = 19
    static let t: UInt8          = 20
    static let y: UInt8          = 21
    static let u: UInt8          = 22
    static let i: UInt8          = 23
    static let o: UInt8          = 24
    static let p: UInt8          = 25
    static let lBracket: UInt8   = 26
    static let rBracket: UInt8   = 27
    static let enter: UInt8      = 28
    static let lControl: UInt8   = 29
    static let a: UInt8          = 30
    static let s: UInt8          = 31
    static let d: UInt8          = 32
    static let f: UInt8          = 33
    static let g: UInt8          = 34
    static let h: UInt8          = 35
    static let j: UInt8          = 36
    static let k: UInt8          = 37
    static let l: UInt8          = 38
    static let semicolon: UInt8  = 39
    static let apostrophe: UInt8 = 40
    static let grave: UInt8      = 41
    static let lShift: UInt8     = 42
    static let backslash: UInt8  = 43
    static let z: UInt8          = 44
    static let x: UInt8          = 45
    static let c: UInt8          = 46
    static let v: UInt8          = 47
    static let b: UInt8          = 48
    static let n: UInt8          = 49
    static let m: UInt8          = 50
    static let comma: UInt8      = 51
    static let period: UInt8     = 52
    static let slash: UInt8      = 53
    static let rShift: UInt8     = 54
    static let multiply: UInt8   = 55
    static let lAlt: UInt8       = 56
    static let space: UInt8      = 57
    static let capsLock: UInt8   = 58
    static let f1: UInt8         = 59
    static let f2: UInt8         = 60
    static let f3: UInt8         = 61
    static let f4: UInt8         = 62
    static let f5: UInt8         = 63
    static let f6: UInt8         = 64
    static let f7: UInt8         = 65
    static let f8: UInt8         = 66
    static let f9: UInt8         = 67
    static let f10: UInt8        = 68
    static let f11: UInt8        = 87
    static let f12: UInt8        = 88
    static let rControl: UInt8   = 157
    static let rAlt: UInt8       = 184
    static let home: UInt8       = 199
    static let up: UInt8         = 200
    static let pageUp: UInt8     = 201
    static let left: UInt8       = 203
    static let right: UInt8      = 205
    static let end: UInt8        = 207
    static let down: UInt8       = 208
    static let pageDown: UInt8   = 209
    static let insert: UInt8     = 210
    static let delete: UInt8     = 211

    static func digitKey(_ slot: Int) -> UInt8 {
        switch slot {
        case 1...9: return UInt8(1 + slot)
        case 0: return key0
        default: return 0
        }
    }

    static func fKey(_ index1Based: Int) -> UInt8 {
        switch index1Based {
        case 1...10: return UInt8(58 + index1Based)
        case 11: return f11
        case 12: return f12
        default: return 0
        }
    }

    /// Maps hardware keyboard UIKeyboardHIDUsage to BF2 DirectInput scan codes.
    static func fromHID(_ usage: UIKeyboardHIDUsage) -> UInt8 {
        switch usage {
        case .keyboardEscape: return escape
        case .keyboard1: return key1
        case .keyboard2: return key2
        case .keyboard3: return key3
        case .keyboard4: return key4
        case .keyboard5: return key5
        case .keyboard6: return key6
        case .keyboard7: return key7
        case .keyboard8: return key8
        case .keyboard9: return key9
        case .keyboard0: return key0
        case .keyboardHyphen: return minus
        case .keyboardEqualSign: return equals
        case .keyboardDeleteOrBackspace: return backspace
        case .keyboardTab: return tab
        case .keyboardQ: return q
        case .keyboardW: return w
        case .keyboardE: return e
        case .keyboardR: return r
        case .keyboardT: return t
        case .keyboardY: return y
        case .keyboardU: return u
        case .keyboardI: return i
        case .keyboardO: return o
        case .keyboardP: return p
        case .keyboardOpenBracket: return lBracket
        case .keyboardCloseBracket: return rBracket
        case .keyboardReturnOrEnter: return enter
        case .keyboardLeftControl: return lControl
        case .keyboardA: return a
        case .keyboardS: return s
        case .keyboardD: return d
        case .keyboardF: return f
        case .keyboardG: return g
        case .keyboardH: return h
        case .keyboardJ: return j
        case .keyboardK: return k
        case .keyboardL: return l
        case .keyboardSemicolon: return semicolon
        case .keyboardQuote: return apostrophe
        case .keyboardGraveAccentAndTilde: return grave
        case .keyboardLeftShift: return lShift
        case .keyboardBackslash: return backslash
        case .keyboardZ: return z
        case .keyboardX: return x
        case .keyboardC: return c
        case .keyboardV: return v
        case .keyboardB: return b
        case .keyboardN: return n
        case .keyboardM: return m
        case .keyboardComma: return comma
        case .keyboardPeriod: return period
        case .keyboardSlash: return slash
        case .keyboardRightShift: return rShift
        case .keyboardLeftAlt: return lAlt
        case .keyboardSpacebar: return space
        case .keyboardCapsLock: return capsLock
        case .keyboardF1: return f1
        case .keyboardF2: return f2
        case .keyboardF3: return f3
        case .keyboardF4: return f4
        case .keyboardF5: return f5
        case .keyboardF6: return f6
        case .keyboardF7: return f7
        case .keyboardF8: return f8
        case .keyboardF9: return f9
        case .keyboardF10: return f10
        case .keyboardF11: return f11
        case .keyboardF12: return f12
        case .keyboardRightControl: return rControl
        case .keyboardRightAlt: return rAlt
        case .keyboardHome: return home
        case .keyboardUpArrow: return up
        case .keyboardPageUp: return pageUp
        case .keyboardLeftArrow: return left
        case .keyboardRightArrow: return right
        case .keyboardEnd: return end
        case .keyboardDownArrow: return down
        case .keyboardPageDown: return pageDown
        case .keyboardInsert: return insert
        case .keyboardDeleteForward: return delete
        default: return 0
        }
    }
}
