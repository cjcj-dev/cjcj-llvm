; RUN: not llc -mtriple=x86_64-linux-gnu -verify-machineinstrs -cj-verify-frame-symmetry %s -o /dev/null 2>&1 | FileCheck %s

; CHECK: The stacksize of too_large exceeds cangjie max stacksize(2GB).
define void @too_large() "frame-pointer"="all" gc "cangjie" {
  %p = alloca [2147483648 x i8], align 16
  store volatile i8 0, ptr %p
  ret void
}
