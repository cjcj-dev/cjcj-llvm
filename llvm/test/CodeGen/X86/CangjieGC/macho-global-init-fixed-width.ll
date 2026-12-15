; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: llc --cangjie-pipeline -mtriple=x86_64-apple-macosx15.0 < %s | FileCheck %s
; RUN: llc --cangjie-pipeline -mtriple=aarch64-apple-darwin < %s | FileCheck %s

; Mach-O emits fixed-width function-pointer entries in __cjglobalFunc
; identically to ELF/COFF, without trailing variable-length symbol name strings
; or padding bytes.

define void @_CGP4test2iiHv() "cjinit" gc "cangjie" {
entry:
  ret void
}

!llvm.module.flags = !{!0}
!pkg_init_func = !{!1}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"macho_init_test"}
!1 = !{!"_CGP4test2iiHv"}

; CHECK: .section __DATA_CONST,__cjglobalFunc,regular,no_dead_strip
; CHECK-NEXT: .p2align 3
; CHECK-NEXT: .quad Lfunc_begin0
; CHECK-NOT: .asciz
; CHECK-NOT: .ascii
; CHECK-NOT: .space
; CHECK: .section __DATA_CONST,__cjstrpooldict
