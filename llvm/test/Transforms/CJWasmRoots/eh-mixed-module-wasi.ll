; On both wasm32 targets only the Cangjie landingpad becomes a catch_all.
; RUN: llc -O2 %s -o - | FileCheck %s
; RUN: llc -O0 %s -o - | FileCheck %s
; RUN: opt -mtriple=wasm32-unknown-unknown -passes=cj-wasm-roots,verify %s -o %t.bc
; RUN: llc -O2 %t.bc -o - | FileCheck %s --check-prefixes=CHECK,ROOTS
; RUN: llc -mtriple=wasm32-unknown-unknown -O0 %s -o - | FileCheck %s
; RUN: llc -mtriple=wasm32-unknown-unknown -wasm-enable-eh=false %s -o - | FileCheck %s --check-prefix=NOEH
; RUN: llc -mtriple=wasm64-unknown-wasi %s -o - | FileCheck %s --check-prefix=NOEH
; RUN: llc -mtriple=wasm32-unknown-emscripten %s -o - | FileCheck %s --check-prefix=NOEH
target datalayout = "e-m:e-p:32:32-p1:32:32-i64:64-n32:64-S128-ni:1"
target triple = "wasm32-unknown-wasi"

declare void @may_throw()
declare void @after(i8*)
declare i32 @__gxx_personality_v0(...)

define i32 @foreign() personality i32 (...)* @__gxx_personality_v0 {
entry:
  invoke void @may_throw() to label %ok unwind label %catch
ok:
  ret i32 0
catch:
  %lp = landingpad {i8*, i32} cleanup
  %selector = extractvalue {i8*, i32} %lp, 1
  ret i32 %selector
}

define void @g() gc "cangjie" personality i32 (...)* @"__cj_personality_v0$" {
entry:
  invoke void @may_throw() to label %ok unwind label %cleanup
ok:
  ret void
cleanup:
  %lp = landingpad token
          cleanup
  call void @after(i8* null)
  resume token %lp
}

define private i32 @"__cj_personality_v0$"(...) {
  ret i32 0
}

; CHECK-LABEL: foreign:
; CHECK-NOT: catch_all
; CHECK-NOT: CJ_MCC_WasmRethrow
; CHECK-LABEL: g:
; CHECK: {{^[ 	]+}}try
; CHECK: call may_throw
; CHECK: catch_all
; ROOTS: i32.store __cj_root_top
; CHECK: call after
; CHECK: call CJ_MCC_WasmRethrow

; NOEH-LABEL: g:
; NOEH-NOT: {{^[ 	]+}}try
; NOEH: call may_throw
; NOEH-NOT: catch_all
; NOEH-NOT: CJ_MCC_WasmRethrow
; NOEH: end_function
