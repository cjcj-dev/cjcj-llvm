; Verify LTO::checkCJBC owns sourceFileName across ThinLTO module lifetime
; when reporting a non-CJBC module among multiple ThinLTO inputs.
;
; RUN: rm -rf %t && split-file %s %t
; RUN: opt -module-summary %t/with_cjbc.ll -o %t/with_cjbc.bc
; RUN: opt -module-summary %t/missing_cjbc.ll -o %t/missing_cjbc.bc
; RUN: not --crash llvm-lto2 run -cangjie-pipeline -o %t/out \
; RUN:   %t/with_cjbc.bc -r %t/with_cjbc.bc,cj_valid_func,px \
; RUN:   %t/missing_cjbc.bc -r %t/missing_cjbc.bc,non_cj_func,px \
; RUN:   2>&1 | FileCheck %s
;
; Positive control: valid CJBC ThinLTO module passes checkCJBC cleanly.
; RUN: llvm-lto2 run -cangjie-pipeline -o %t/out_ok \
; RUN:   %t/with_cjbc.bc -r %t/with_cjbc.bc,cj_valid_func,px
;
; CHECK: LLVM ERROR: Only allow module from cangjie bc files for cangjie LTO!non_cangjie_thinlto_missing_cjbc_diagnostic_target_unique_long_filename_0123456789abcdef_end.c

;--- with_cjbc.ll
source_filename = "cangjie_thinlto_valid_module_with_cjbc_metadata_long_filename_padding_0123456789abcdef.cj"
target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

define void @cj_valid_func() {
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"CJBC", i32 1}

;--- missing_cjbc.ll
source_filename = "non_cangjie_thinlto_missing_cjbc_diagnostic_target_unique_long_filename_0123456789abcdef_end.c"
target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

define void @non_cj_func() {
  ret void
}
