import CoreGraphics
import ZeroKitCore

/// A size a style is made of: a number, a `Token`, or anything worked out from some. It's read as it's drawn, so a
/// tuned token shows in the next frame.
public struct Size: Sendable, ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral {
  /// Where it comes from.
  public enum Source: Sendable {
    case fixed(CGFloat)
    case token(Token)
    case computed(@Sendable () -> CGFloat)
  }
  public let source: Source

  /// Of corners: as round as they go.
  public static let round = Size(.infinity)

  public init(_ points: CGFloat) { source = .fixed(points) }
  public init(_ token: Token) { source = .token(token) }
  public init(_ compute: @escaping @Sendable () -> CGFloat) { source = .computed(compute) }
  public init(floatLiteral value: Double) { source = .fixed(CGFloat(value)) }
  public init(integerLiteral value: Int) { source = .fixed(CGFloat(value)) }

  public var cg: CGFloat {
    switch source {
    case .fixed(let points): points
    case .token(let token): token.cg
    case .computed(let compute): compute()
    }
  }
}

/// A text style a style is made of: a plain one, or a `TextToken` read as it's drawn.
public struct Lettering: Sendable {
  private let plain: TextStyle?
  /// Nil: a plain style.
  public let token: TextToken?

  public init(_ style: TextStyle) { (plain, token) = (style, nil) }
  public init(_ token: TextToken) { (plain, self.token) = (nil, token) }

  public var value: TextStyle { plain ?? token!.value }
}
