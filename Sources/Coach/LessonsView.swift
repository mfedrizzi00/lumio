import SwiftUI

struct LessonsView: View {
    let start: (Lesson) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(Lesson.all) { lesson in
                NavigationLink(lesson.title) {
                    LessonPage(lesson: lesson) {
                        start(lesson)
                        dismiss()
                    }
                }
                .listRowBackground(Color.graphite)
            }
            .scrollContentBackground(.hidden)
            .background(Color.ink)
            .navigationTitle("Mini-lezioni")
            .navigationBarTitleDisplayMode(.inline)
        }
        .tint(Color.gold)
        .preferredColorScheme(.dark)
    }
}

private struct LessonPage: View {
    let lesson: Lesson
    let tryIt: () -> Void
    @State private var chosen: Int?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(lesson.text).font(.body)
                Text(lesson.question).font(.headline).foregroundStyle(Color.gold)
                ForEach(Array(lesson.answers.enumerated()), id: \.offset) { index, answer in
                    Button {
                        Haptics.tap()
                        chosen = index
                    } label: {
                        HStack {
                            Text(answer)
                            Spacer()
                            if chosen != nil && index == lesson.correct {
                                Image(systemName: "checkmark").foregroundStyle(Color.gold)
                            } else if chosen == index {
                                Image(systemName: "xmark").foregroundStyle(Color.amber)
                            }
                        }
                        .padding(12)
                        .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.small))
                    }
                    .buttonStyle(PressStyle())
                }
                if let chosen {
                    Text((chosen == lesson.correct ? "Giusto. " : "Non proprio. ") + lesson.explanation)
                        .font(.callout).foregroundStyle(Color.muted)
                }
                GoldButton(title: "Prova sulla fotocamera", action: tryIt)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.ink.ignoresSafeArea())
        .navigationTitle(lesson.title)
    }
}
