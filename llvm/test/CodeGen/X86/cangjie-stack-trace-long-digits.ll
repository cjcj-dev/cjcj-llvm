; RUN: llc -mtriple=x86_64-unknown-linux-gnu < %s | FileCheck %s

; A digit run in a symbol name is only a length prefix if its value fits the
; rest of the name. 4294967297 is 1 modulo 2^32 and must not split "abc".

; CHECK-LABEL: .Lstr_pool_dict.1:
; CHECK-NEXT:  .ascii "wrap,"
; CHECK-NEXT:  .ascii "4294967297,"
; CHECK-NEXT:  .ascii "abc,"
; CHECK-NEXT:  .ascii "huge,"
; CHECK-NEXT:  .ascii "99999999999999999999999999,"
; CHECK-NEXT:  .ascii "pre,"
; CHECK-NEXT:  .ascii "3xyz,"
; CHECK-NEXT:  .ascii "w,"

define void @wrap4294967297abc() gc "cangjie" {
  ret void
}

define void @huge99999999999999999999999999abc() gc "cangjie" {
  ret void
}

; Valid prefixes still split the name.
define void @pre3xyzw() gc "cangjie" {
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"test"}
