; REQUIRES: x86-registered-target, aarch64-registered-target
; RUN: llc --opaque-pointers --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -o - %s | FileCheck %s --check-prefix=ELF
; RUN: llc --opaque-pointers --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -o - %s | FileCheck %s --check-prefix=ELF
; RUN: llc --opaque-pointers --cangjie-pipeline -mtriple=aarch64-apple-darwin -o - %s | FileCheck %s --check-prefix=MACHO
; RUN: llc --opaque-pointers --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -filetype=obj -o /dev/null %s
; RUN: llc --opaque-pointers --cangjie-pipeline -mtriple=aarch64-apple-darwin -filetype=obj -o /dev/null %s
;
; Verify W13:
; 1. Cangjie functions without EH call sites omit CJ_except_table and the legacy
;    0x55555555 (1431655765) sentinel header, emitting a 0 EHTable offset in
;    cjmeta_methodinfo.
; 2. Cangjie functions with an invoke + landingpad still emit CJ_except_table
;    and a non-zero EHTable reference in cjmeta_methodinfo.

declare void @may_throw()
declare i32 @"__cj_personality_v0$"(...)

; ELF-NOT: 1431655765
; ELF-NOT: 0x55555555
; ELF-NOT: CJ_except_table0:
; ELF:     CJ_except_table1:
; ELF-LABEL: .Lmethod_desc.no_callsite_fn:
; ELF:     .{{(long|word)}} 0
; ELF-NEXT: .org .Lmethod_desc.no_callsite_fn+28, 0
; ELF-LABEL: .Lmethod_desc.with_invoke_fn:
; ELF:     .{{(long|word)}} CJ_except_table1-
;
; MACHO-NOT: 1431655765
; MACHO-NOT: 0x55555555
; MACHO-NOT: CJ_except_table0:
; MACHO:     CJ_except_table1:
; MACHO-LABEL: .Lmethod_desc.w13_eh_pkg._no_callsite_fn:
; MACHO:     .quad 0
; MACHO-LABEL: .Lmethod_desc.w13_eh_pkg._with_invoke_fn:
; MACHO:     .quad CJ_except_table1

define i64 @no_callsite_fn(i64 %x) gc "cangjie" personality ptr @"__cj_personality_v0$" {
entry:
  %y = add i64 %x, 1
  ret i64 %y
}

define i64 @with_invoke_fn(i64 %x) gc "cangjie" personality ptr @"__cj_personality_v0$" {
entry:
  invoke void @may_throw()
          to label %cont unwind label %lpad

cont:
  ret i64 %x

lpad:
  %lp = landingpad { ptr, i32 }
          catch ptr null
  ret i64 0
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"w13_eh_pkg"}
