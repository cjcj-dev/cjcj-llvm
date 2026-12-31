; RUN: llc -mtriple=x86_64-unknown-linux-gnu -stop-after=prolog-epilog %s -o %t.mir
; RUN: llc -start-after=prolog-epilog %t.mir -o /dev/null
; RUN: sed "s/offset: -24, size: 8/offset: -28, size: 8/" %t.mir > %t.bad.mir
; RUN: not --crash llc -start-after=prolog-epilog %t.bad.mir -o /dev/null 2>&1 | FileCheck %s

; Saves are encoded in slots, so a misaligned offset cannot be represented.
; CHECK: LLVM ERROR: Cangjie stackmap callee-saved offset should be slot aligned

declare cangjiegccc void @callee()

define void @caller() "frame-pointer"="all" gc "cangjie" {
  call void asm sideeffect "", "~{rbx}"()
  call cangjiegccc void @callee()
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"test"}
