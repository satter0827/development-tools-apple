import ExampleCore
import Testing

@Test func independentCounters() {
  var first = Counter()
  let second = Counter()
  first.increment()
  #expect(first.value == 1)
  #expect(second.value == 0)
}
