; RUN: llc -mtriple=x86_64-linux-gnu -function-sections < %s | FileCheck %s
;
; The first definition is discardable, but its stack map is also used by
; an ordinary function. The middle leaf has the same frame size and saves a
; different register. Its function name also reserves the first shared ID.
; CHECK: .section cjmeta_stackmap,"a",@progbits{{$}}
; CHECK-NEXT: .Lstack_map.shared.1:
; CHECK: .Lstack_map.first = .Lstack_map.shared.1
; CHECK-NEXT: .Lstack_map.shared.2:
; CHECK: .Lstack_map.shared.0 = .Lstack_map.shared.2
; CHECK-NEXT: .Lstack_map.last = .Lstack_map.shared.1
; CHECK-NOT: .section cjmeta_stackmap
; CHECK: .section cjmeta_methodinfo,"aG",@progbits,first,comdat,

$first = comdat any

define linkonce_odr void @first() #0 comdat gc "cangjie" {
  call void asm sideeffect "", "~{rbx}"()
  ret void
}

define void @shared.0() #0 gc "cangjie" {
  call void asm sideeffect "", "~{r12}"()
  ret void
}

define void @last() #0 gc "cangjie" {
  call void asm sideeffect "", "~{rbx}"()
  ret void
}

attributes #0 = { nounwind "gc-leaf-function" }
