@_exported import Combined
@MainActor public protocol View { associatedtype Body: View; @ViewBuilder var body: Body { get } }
extension Never: View { public var body: Never { fatalError() } }
public struct M: View { nonisolated public init() {}; public var body: Never { fatalError() } }
@resultBuilder public struct ViewBuilder {
 public static func buildExpression<V: View>(_ v: V) -> V { v }
 public static func buildBlock() -> M { M() }
 public static func buildBlock<V: View>(_ v: V) -> V { v }
 public static func buildBlock<each V: View>(_ v: repeat each V) -> M { M() }
 public static func buildOptional<V: View>(_ v: V?) -> V? { v }
 public static func buildEither<A: View, B: View>(first: A) -> E2<A, B> { E2() }
 public static func buildEither<A: View, B: View>(second: B) -> E2<A, B> { E2() } }
public struct E2<A, B>: View { nonisolated public init() {}; public var body: Never { fatalError() } }
extension Optional: View where Wrapped: View { public var body: M { M() } }
public protocol ShapeStyle {}
public protocol Shape: View { func path(in r: CGRect) -> Path }
extension Shape { public var body: M { M() }; public func path(in r: CGRect) -> Path { Path() }
 public func fill<S: ShapeStyle>(_ s: S, style: FillStyle = FillStyle()) -> some View { M() }
 public func stroke<S: ShapeStyle>(_ s: S, lineWidth: CGFloat = 1) -> some View { M() }
 public func stroke<S: ShapeStyle>(_ s: S, style: StrokeStyle) -> some View { M() }
 public func strokeBorder<S: ShapeStyle>(_ s: S, lineWidth: CGFloat = 1) -> some View { M() } }
public struct FillStyle { public init(eoFill: Bool = false) {} }
public struct StrokeStyle { public enum C { case round }; public init(lineWidth: CGFloat = 1, lineCap: C = .round, lineJoin: C = .round, dash: [CGFloat] = []) {} }
public struct Path: Shape { nonisolated public init() {}; nonisolated public init(ellipseIn: CGRect) {}; nonisolated public init(_ f: (inout Path) -> Void) {}
 nonisolated public mutating func move(to: CGPoint) {}; nonisolated public mutating func addLine(to: CGPoint) {}; nonisolated public mutating func addRect(_ r: CGRect) {} }
public struct Circle: Shape { public init() {} }; public struct Capsule: Shape { public init() {} }; public struct Rectangle: Shape { public init() {} }
public struct RoundedRectangle: Shape { public init(cornerRadius: CGFloat) {} }
public struct Color: View, ShapeStyle, Equatable { public enum S { case displayP3 }
 public init(red: Double, green: Double, blue: Double) {}; public init(_ s: S, red: Double, green: Double, blue: Double) {}
 public static let white = Color(red: 0, green: 0, blue: 0), black = Color(red: 0, green: 0, blue: 0), clear = Color(red: 0, green: 0, blue: 0)
 public func opacity(_ v: Double) -> Color { self }; public var body: M { M() } }
public struct HS: ShapeStyle {}
public struct LinearGradient: View, ShapeStyle { public enum U { case top, bottom, leading, trailing }; public init(colors: [Color], startPoint: U, endPoint: U) {}; public var body: M { M() } }
public struct TextField<F>: View { public var body: M { M() } }
extension TextField where F == Never { public init(_ t: String, text: Binding<String>, axis: Axis = .horizontal) {} }
extension TextField where F: ParseableFormatStyle { public init(_ t: String, value: Binding<F.FormatInput?>, format: F) {} }
public protocol ParseableFormatStyle { associatedtype FormatInput }
public struct NumF: ParseableFormatStyle { public typealias FormatInput = Double; public enum Pr { case fractionLength(ClosedRange<Int>) }; public func precision(_ p: Pr) -> NumF { self } }
extension ParseableFormatStyle where Self == NumF { public static var number: NumF { NumF() } }
public enum Axis { case horizontal, vertical }
public struct Slider: View { public init(value: Binding<Double>, in: ClosedRange<Double>) {}; public var body: M { M() } }
public struct Picker<T: Hashable>: View { public init<C: View>(_ t: String, selection: Binding<T>, @ViewBuilder content: () -> C) {}; public var body: M { M() } }
public struct Angle { public static func degrees(_ d: Double) -> Angle { Angle() } }
public enum KB { case decimalPad }
public struct AnyT {}
@propertyWrapper public struct AppStorage<T> { public init(wrappedValue: T, _ k: String) {}; public var wrappedValue: T { get { fake() } nonmutating set {} }; public var projectedValue: Binding<T> { fake() } }
@MainActor public protocol UIViewRepresentable: View { associatedtype V: UIView; typealias Context = AnyT; func makeUIView(context: Context) -> V; func updateUIView(_ v: V, context: Context) }
extension UIViewRepresentable { public var body: M { M() } }
public class UIViewController {}; public class UIActivityViewController: UIViewController { public init(activityItems: [Any], applicationActivities: [Any]?) {} }
@MainActor public protocol UIViewControllerRepresentable: View { associatedtype V: UIViewController; typealias Context = AnyT; func makeUIViewController(context: Context) -> V; func updateUIViewController(_ v: V, context: Context) }
extension UIViewControllerRepresentable { public var body: M { M() } }
public protocol Transferable { associatedtype R: TransferRepresentation; static var transferRepresentation: R { get } }
public protocol TransferRepresentation {}
public struct ReceivedTransferredFile { public var file: URL }
public struct FileRepresentation: TransferRepresentation { public init<T>(importedContentType: UTType, importing: @escaping @Sendable (ReceivedTransferredFile) async throws -> T) {} }
public struct SequenceGesture<A: Gesture, B: Gesture>: Gesture { public enum Value { case first(A.Value), second(A.Value, B.Value?) } }
public struct SimultaneousGesture<A: Gesture, B: Gesture>: Gesture { public struct Value {} }
extension Gesture { public func sequenced<B: Gesture>(before: B) -> SequenceGesture<Self, B> { SequenceGesture() }; public func simultaneously<B: Gesture>(with: B) -> SimultaneousGesture<Self, B> { SimultaneousGesture() } }
public struct LongPressGesture: Gesture { public typealias Value = Bool; public init(minimumDuration: Double) {} }
extension ShapeStyle where Self == Color { public static var white: Color { Color.white }; public static var black: Color { Color.black } }
public struct Font { public typealias Weight = W; public enum W { case ultraLight, light, regular, medium, semibold }; public static func system(size: CGFloat, weight: W? = nil) -> Font { Font() }
 public static let caption2 = Font(), footnote = Font(), headline = Font(); public func monospacedDigit() -> Font { self } }
public struct Edge { public struct Set: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
 public static let all = Set(rawValue: 1), horizontal = Set(rawValue: 1), vertical = Set(rawValue: 1), top = Set(rawValue: 1), bottom = Set(rawValue: 1), leading = Set(rawValue: 1), trailing = Set(rawValue: 1) } }
public struct Alignment { public static let center = Self(), leading = Self(), trailing = Self(), top = Self(), topLeading = Self(), bottomLeading = Self(), topTrailing = Self(), bottomTrailing = Self(), bottom = Self() }
public enum HorizontalAlignment { case leading, center, trailing }; public enum VerticalAlignment { case top, center, bottom, lastTextBaseline }
public enum TextAlignment { case center, leading, trailing }; public enum Visibility { case automatic, visible }; public enum ColorScheme { case dark }; public enum TextCase { case uppercase }
public enum ControlSize { case large }; public enum ContentMode { case fit, fill }; public enum ScenePhase { case active, inactive, background }
public struct PresentationDetent: Hashable { public static let medium = Self(), large = Self() }
public struct AccessibilityTraits: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let isSelected = Self(rawValue: 1), isButton = Self(rawValue: 2) }
public enum AccessibilityAdjustmentDirection { case increment, decrement }
public struct Animation { public static func spring(response: Double, dampingFraction: Double) -> Animation { Animation() } }
public func withAnimation<R>(_ a: Animation?, _ b: () throws -> R) rethrows -> R { try b() }
public struct ButtonStyleConfiguration { public var label: M { M() }; public var isPressed: Bool { true } }
@MainActor public protocol ButtonStyle { associatedtype B: View; typealias Configuration = ButtonStyleConfiguration; @ViewBuilder func makeBody(configuration: Configuration) -> B }
@MainActor public protocol ViewModifier { associatedtype B: View; typealias Content = M; @ViewBuilder func body(content: Content) -> B }
public enum ButtonRole { case destructive, cancel }
public struct Button: View { public init<L: View>(role: ButtonRole? = nil, action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> L) {}
 public init(_ t: String, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) {}; public var body: M { M() } }
public struct Menu: View { public init<C: View, L: View>(@ViewBuilder content: () -> C, @ViewBuilder label: () -> L) {}; public var body: M { M() } }
public struct Label: View { public init(_ t: String, systemImage: String) {}; public var body: M { M() } }
public struct Text: View { public init(_ s: String) {}; public func font(_ f: Font?) -> Text { self }; public func foregroundColor(_ c: Color?) -> Text { self }; public var body: M { M() } }
public struct Image: View { public init(systemName: String) {}; public init(decorative: CGImage, scale: CGFloat) {}; public init(uiImage: UIImage) {}; public func resizable() -> Image { self }; public func scaledToFill() -> some View { M() }; public func scaledToFit() -> some View { M() }; public var body: M { M() } }
public struct Spacer: View { public init(minLength: CGFloat?) {};  public init() {}; public var body: M { M() } }; public struct EmptyView: View { public init() {}; public var body: M { M() } }
public struct ProgressView: View { public init() {}; public init(value: Double) {}; public var body: M { M() } }
public struct Group<C: View>: View { public init(@ViewBuilder content: () -> C) {}; public var body: M { M() } }
public struct VStack<C: View>: View { public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> C) {}; public var body: M { M() } }
public struct HStack<C: View>: View { public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> C) {}; public var body: M { M() } }
public struct ZStack<C: View>: View { public init(alignment: Alignment = .center, @ViewBuilder content: () -> C) {}; public var body: M { M() } }
public struct ScrollView<C: View>: View { public init(_ a: Edge.Set = .vertical, showsIndicators: Bool = true, @ViewBuilder content: () -> C) {}; public var body: M { M() } }
public struct GridItem { public enum S { case flexible(minimum: CGFloat = 1, maximum: CGFloat = 2) }; public init(_ s: S = .flexible(), spacing: CGFloat? = nil) {} }
public struct LazyVGrid<C: View>: View { public init(columns: [GridItem], spacing: CGFloat? = nil, @ViewBuilder content: () -> C) {}; public var body: M { M() } }
public struct ForEach<D: RandomAccessCollection, I: Hashable, C: View>: View { public init(_ d: D, id: KeyPath<D.Element, I>, @ViewBuilder content: @escaping (D.Element) -> C) {}; public var body: M { M() } }
extension ForEach where D.Element: Identifiable, I == D.Element.ID { public init(_ d: D, @ViewBuilder content: @escaping (D.Element) -> C) {} }
public struct GeometryProxy { public var size: CGSize { .zero } }
public struct GeometryReader<C: View>: View { public init(@ViewBuilder content: @escaping (GeometryProxy) -> C) {}; public var body: M { M() } }
public struct GraphicsContext { public struct Sh { public static func color(_ c: Color) -> Sh { Sh() } }; public func stroke(_ p: Path, with: Sh, lineWidth: CGFloat = 1) {}; public func stroke(_ p: Path, with: Sh, style: StrokeStyle) {}; public func fill(_ p: Path, with: Sh) {}; public func draw(_ t: Text, at: CGPoint) {}; public func draw(_ i: Image, in: CGRect) {} }
public struct Canvas: View { public init(renderer: @escaping (inout GraphicsContext, CGSize) -> Void) {}; public var body: M { M() } }
public struct GestureMask { public static let all = Self(), subviews = Self() }
public protocol Gesture<Value> { associatedtype Value }
public struct GS<V>: Gesture { public typealias Value = V; public func onEnded(_ a: @escaping (V) -> Void) -> GS<V> { self } }
extension Gesture { public func onChanged(_ a: @escaping (Value) -> Void) -> GS<Value> { GS() }; public func onEnded(_ a: @escaping (Value) -> Void) -> GS<Value> { GS() } }
public enum CoordinateSpace { case local, global, named(String) }
public struct DragGesture: Gesture { public struct Value { public var location: CGPoint, startLocation: CGPoint, translation: CGSize }; public init(minimumDistance: CGFloat = 10, coordinateSpace: CoordinateSpace = .local) {} }
public struct MagnifyGesture: Gesture { public struct Value { public var magnification: CGFloat }; public init() {} }
public struct SpatialTapGesture: Gesture { public struct Value { public var location: CGPoint }; public init(count: Int) {} }
@propertyWrapper public struct State<T> { public init(wrappedValue: T) {}; public init(initialValue: T) {}; public var wrappedValue: T { get { fake() } nonmutating set {} }; public var projectedValue: Binding<T> { fake() } }
extension State where T: ExpressibleByNilLiteral { public init() {} }
@propertyWrapper @dynamicMemberLookup public struct Binding<T> { public init(get: @escaping () -> T, set: @escaping (T) -> Void) {}; public var wrappedValue: T { get { fake() } nonmutating set {} }; public var projectedValue: Binding<T> { self }
 public subscript<U>(dynamicMember k: WritableKeyPath<T, U>) -> Binding<U> { fake() } }
@dynamicMemberLookup public struct Wr<O: ObservableObject> { public subscript<U>(dynamicMember k: ReferenceWritableKeyPath<O, U>) -> Binding<U> { fake() } }
@MainActor @propertyWrapper public struct ObservedObject<O: ObservableObject> { public init(wrappedValue: O) {}; public var wrappedValue: O { get { fake() } set {} }; public var projectedValue: Wr<O> { fake() } }
@MainActor @propertyWrapper public struct StateObject<O: ObservableObject> { public init(wrappedValue: @autoclosure @escaping () -> O) {}; public var wrappedValue: O { fake() }; public var projectedValue: Wr<O> { fake() } }
public enum DynamicTypeSize { case large }
public struct EnvironmentValues { public var dynamicTypeSize: DynamicTypeSize { .large }; public var dismiss: DismissAction { DismissAction() }; public var scenePhase: ScenePhase { .active } }
public struct DismissAction { public func callAsFunction() {} }
@propertyWrapper public struct Environment<T> { public init(_ k: KeyPath<EnvironmentValues, T>) {}; public var wrappedValue: T { fake() } }
public struct PhotosPickerItem: Equatable { public var supportedContentTypes: [UTType] { [] }; public var itemIdentifier: String? { nil }; public func loadTransferable<T>(type: T.Type) async throws -> T? { nil } }
public indirect enum PF { case images, videos, current, any(of: [PF]); public static func shared() -> PF { .images } }
public struct PhotosPicker: View { public init<L: View>(selection: Binding<PhotosPickerItem?>, matching: PF, preferredItemEncoding: PF, photoLibrary: PF, @ViewBuilder label: () -> L) {}; public init(_ t: String, selection: Binding<PhotosPickerItem?>, matching: PF) {}; public var body: M { M() } }
extension View {
 public func padding(_ e: Edge.Set = .all, _ n: CGFloat? = nil) -> some View { M() }
 public func padding(_ n: CGFloat) -> some View { M() }
 public func frame(width: CGFloat? = nil, height: CGFloat? = nil, alignment: Alignment = .center) -> some View { M() }
 public func frame(minWidth: CGFloat? = nil, maxWidth: CGFloat? = nil, minHeight: CGFloat? = nil, maxHeight: CGFloat? = nil, alignment: Alignment = .center) -> some View { M() }
 public func font(_ f: Font?) -> some View { M() }
 public func foregroundStyle<S: ShapeStyle>(_ s: S) -> some View { M() }
 public func background<S: ShapeStyle>(_ s: S) -> some View { M() }
 public func background<S: ShapeStyle, T: Shape>(_ s: S, in: T) -> some View { M() }
 public func opacity(_ v: Double) -> some View { M() }
 public func disabled(_ b: Bool) -> some View { M() }
 public func clipped() -> some View { M() }
 public func clipShape<S: Shape>(_ s: S) -> some View { M() }
 public func contentShape<S: Shape>(_ s: S) -> some View { M() }
 public func overlay<V: View>(_ v: V) -> some View { M() }
 public func overlay<V: View>(alignment: Alignment = .center, @ViewBuilder content: () -> V) -> some View { M() }
 public func mask<V: View>(alignment: Alignment = .center, @ViewBuilder _ m: () -> V) -> some View { M() }
 public func buttonStyle<S: ButtonStyle>(_ s: S) -> some View { M() }
 public func accessibilityLabel(_ s: String) -> some View { M() }
 public func accessibilityHint(_ s: String) -> some View { M() }
 public func accessibilityValue(_ s: String) -> some View { M() }
 public func accessibilityElement() -> some View { M() }
 public func accessibilityAddTraits(_ t: AccessibilityTraits) -> some View { M() }
 public func accessibilityAction(_ h: @escaping () -> Void) -> some View { M() }
 public func accessibilityAdjustableAction(_ h: @escaping (AccessibilityAdjustmentDirection) -> Void) -> some View { M() }
 public func scaleEffect(_ s: CGFloat) -> some View { M() }
 public func offset(_ s: CGSize) -> some View { M() }
 public func offset(x: CGFloat = 0, y: CGFloat = 0) -> some View { M() }
 public func position(_ p: CGPoint) -> some View { M() }
 public func position(x: CGFloat = 0, y: CGFloat = 0) -> some View { M() }
 public func gesture<G: Gesture>(_ g: G) -> some View { M() }
 public func gesture<G: Gesture>(_ g: G, including: GestureMask) -> some View { M() }
 public func simultaneousGesture<G: Gesture>(_ g: G) -> some View { M() }
 public func simultaneousGesture<G: Gesture>(_ g: G, including: GestureMask) -> some View { M() }
 public func allowsHitTesting(_ b: Bool) -> some View { M() }
 public func coordinateSpace(name: String) -> some View { M() }
 public func onTapGesture(count: Int = 1, perform: @escaping () -> Void) -> some View { M() }
 public func onLongPressGesture(minimumDuration: Double = 0.5, perform: @escaping () -> Void, onPressingChanged: ((Bool) -> Void)?) -> some View { M() }
 public func sheet<V: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> V) -> some View { M() }
 public func sheet<I: Identifiable, V: View>(item: Binding<I?>, @ViewBuilder content: @escaping (I) -> V) -> some View { M() }
 public func confirmationDialog<A: View, MS: View>(_ t: String, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> MS) -> some View { M() }
 public func onChange<T: Equatable>(of: T, _ a: @escaping (T, T) -> Void) -> some View { M() }
 public func onAppear(_ a: @escaping () -> Void) -> some View { M() }
 public func onDisappear(_ a: @escaping () -> Void) -> some View { M() }
 public func task(_ a: @escaping @MainActor () async -> Void) -> some View { M() }
 public func task<T: Equatable>(id: T, _ a: @escaping @MainActor () async -> Void) -> some View { M() }
 public func tint(_ c: Color?) -> some View { M() }
 public func preferredColorScheme(_ s: ColorScheme?) -> some View { M() }
 public func presentationBackground<S: ShapeStyle>(_ s: S) -> some View { M() }
 public func presentationDetents(_ s: Set<PresentationDetent>) -> some View { M() }
 public func multilineTextAlignment(_ a: TextAlignment) -> some View { M() }
 public func lineLimit(_ n: Int?) -> some View { M() }
 public func minimumScaleFactor(_ v: CGFloat) -> some View { M() }
 public func id<T: Hashable>(_ i: T) -> some View { M() }
 public func modifier<MM: ViewModifier>(_ m: MM) -> some View { M() }
 public func contextMenu<V: View>(@ViewBuilder _ m: () -> V) -> some View { M() }
 public func fileImporter(isPresented: Binding<Bool>, allowedContentTypes: [UTType], onCompletion: @escaping (Result<URL, Error>) -> Void) -> some View { M() }
 public func animation<V: Equatable>(_ a: Animation?, value: V) -> some View { M() }
 public func tracking(_ v: CGFloat) -> some View { M() }
 public func textCase(_ c: TextCase?) -> some View { M() }
 public func layoutPriority(_ v: Double) -> some View { M() }
 public func fixedSize() -> some View { M() }
 public func controlSize(_ c: ControlSize) -> some View { M() }
 public func ignoresSafeArea() -> some View { M() }
 public func aspectRatio(_ r: CGFloat?, contentMode: ContentMode) -> some View { M() }
}
extension View { @_disfavoredOverload public func background<V: View>(_ v: V) -> some View { M() } }
public enum AccC { case ignore, contain }
extension View {
 public func highPriorityGesture<G: Gesture>(_ g: G) -> some View { M() }
 public func rotationEffect(_ a: Angle) -> some View { M() }
 public func zIndex(_ z: Double) -> some View { M() }
 public func tag<T: Hashable>(_ t: T) -> some View { M() }
 public func equatable() -> some View { M() }
 public func shadow(color: Color, radius: CGFloat) -> some View { M() }
 public func keyboardType(_ k: KB) -> some View { M() }
 public func interactiveDismissDisabled(_ b: Bool) -> some View { M() }
 public func lineLimit(_ r: ClosedRange<Int>) -> some View { M() }
 public func lineLimit(_ n: Int, reservesSpace: Bool) -> some View { M() }
 public func background<V: View>(alignment: Alignment = .center, @ViewBuilder content: () -> V) -> some View { M() }
 public func alert<A: View>(_ t: String, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A) -> some View { M() }
 public func alert<A: View, MS: View>(_ t: String, isPresented: Binding<Bool>, @ViewBuilder actions: () -> A, @ViewBuilder message: () -> MS) -> some View { M() }
 public func contextMenu<V: View, P: View>(@ViewBuilder menuItems: () -> V, @ViewBuilder preview: () -> P) -> some View { M() }
 public func photosPicker(isPresented: Binding<Bool>, selection: Binding<[PhotosPickerItem]>, matching: PF?, preferredItemEncoding: PF, photoLibrary: PF) -> some View { M() }
 public func fileImporter(isPresented: Binding<Bool>, allowedContentTypes: [UTType], allowsMultipleSelection: Bool, onCompletion: @escaping (Result<[URL], Error>) -> Void) -> some View { M() }
 public func accessibilityElement(children: AccC) -> some View { M() }
}

public struct AnyTransition { public static let opacity = AnyTransition(); public static func scale(scale: CGFloat) -> AnyTransition { AnyTransition() }; public func combined(with: AnyTransition) -> AnyTransition { self } }
extension View { public func transition(_ t: AnyTransition) -> some View { M() }; public func onOpenURL(perform: @escaping (URL) -> Void) -> some View { M() } }
extension View { public func fixedSize(horizontal: Bool, vertical: Bool) -> some View { self } }
extension Text { public func monospacedDigit() -> Text { self } }
extension View { public func sheet<C: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)?, @ViewBuilder content: @escaping () -> C) -> some View { M() } }
extension AnyTransition { public enum E2 { case bottom, top }; public static func move(edge: E2) -> AnyTransition { AnyTransition() } }
public struct ContentTransition { public static func numericText() -> ContentTransition { ContentTransition() } }
public struct UnitPoint: Equatable { public var x: CGFloat, y: CGFloat; public init(x: CGFloat, y: CGFloat) { self.x = x; self.y = y }; public static let center = UnitPoint(x: 0.5, y: 0.5) }
@propertyWrapper public struct Namespace { public struct ID {}; public init() {}; public var wrappedValue: ID { ID() } }
public enum BounceB { case basedOnSize }
public struct ViewThatFits: View { public enum A { case vertical }; public init<C: View>(in: A, @ViewBuilder content: () -> C) {}; public var body: M { M() } }
public struct Toggle: View { public init(_ t: String, isOn: Binding<Bool>) {}; public var body: M { M() } }
public struct NavigationStack: View { public init<C: View>(@ViewBuilder content: () -> C) {}; public var body: M { M() } }
public struct List: View { public init<D: RandomAccessCollection, C: View>(_ d: D, @ViewBuilder content: @escaping (D.Element) -> C) where D.Element: Identifiable {}; public var body: M { M() } }
public struct NavigationLink: View { public init<C: View>(_ t: String, @ViewBuilder destination: () -> C) {}; public var body: M { M() } }
public struct CaptureEvent { public enum P { case began, ended, cancelled }; public var phase: P }
public enum TDM { case inline }
public struct SecSt: ShapeStyle {}
extension ShapeStyle where Self == SecSt { public static var secondary: SecSt { SecSt() } }
extension Color { public static let red = Color(red: 0, green: 0, blue: 0), green = Color(red: 0, green: 0, blue: 0), blue = Color(red: 0, green: 0, blue: 0) }
extension ShapeStyle where Self == Color { public static var red: Color { Color.red }; public static var green: Color { Color.green }; public static var blue: Color { Color.blue } }
extension Font { public static let subheadline = Font(), caption = Font(), body = Font(), callout = Font(); public func bold() -> Font { self }; public func weight(_ w: W) -> Font { self } }
extension Animation { public static func easeOut(duration: Double) -> Animation { Animation() }; public static func easeInOut(duration: Double) -> Animation { Animation() } }
extension Path { public mutating func closeSubpath() {} }
extension Shape { public func trim(from: CGFloat, to: CGFloat) -> some Shape { Path() } }
extension View {
 public func contentTransition(_ t: ContentTransition) -> some View { M() }
 public func matchedGeometryEffect(id: String, in: Namespace.ID) -> some View { M() }
 public func scrollBounceBehavior(_ b: BounceB) -> some View { M() }
 public func scaleEffect(_ s: CGFloat, anchor: UnitPoint) -> some View { M() }
 public func fullScreenCover<V: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)?, @ViewBuilder content: @escaping () -> V) -> some View { M() }
 public func onCameraCaptureEvent(_ a: @escaping (CaptureEvent) -> Void) -> some View { M() }
 public func listRowBackground(_ c: Color) -> some View { M() }; public func scrollContentBackground(_ v: Vis2) -> some View { M() }
 public func navigationTitle(_ t: String) -> some View { M() }; public func navigationBarTitleDisplayMode(_ m: TDM) -> some View { M() }
 public func onLongPressGesture(perform: @escaping () -> Void) -> some View { M() }
}
public enum Vis2 { case hidden }

public func withAnimation<R>(_ b: () throws -> R) rethrows -> R { try b() }
extension Button { public init(_ t: String, systemImage: String, action: @escaping @MainActor () -> Void) { self.init(t, action: action) } }
