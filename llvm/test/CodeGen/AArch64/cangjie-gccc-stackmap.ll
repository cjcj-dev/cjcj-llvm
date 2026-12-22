; RUN: not --crash llc -mtriple=aarch64-linux-gnu < %s -o /dev/null 2>&1 | FileCheck %s
; RUN: not --crash llc -mtriple=arm64-apple-darwin < %s -o /dev/null 2>&1 | FileCheck %s

; A cangjiegccc function saves x0, which the stack map of a managed function
; has no encoding for. Only x19-x30 and d8-d15 can be recorded.
; CHECK: LLVM ERROR: Cangjie stackmap cannot encode a callee-saved register

define cangjiegccc void @managed() gc "cangjie" {
  call void asm sideeffect "", "~{x0}"()
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
