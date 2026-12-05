; RUN: opt -cangjie-pipeline -passes='default<O2>' -S %s -o %t.ll
; RUN: FileCheck %s --check-prefix=IR < %t.ll
; RUN: opt -mtriple=wasm32-unknown-wasi -passes=cj-wasm-roots,verify -S %s | FileCheck %s --check-prefix=IR
; RUN: llc -mattr=+atomics,+bulk-memory %t.ll -o - | FileCheck %s --check-prefix=TLS
; RUN: llc -mattr=-atomics,+bulk-memory %t.ll -o - | FileCheck %s --check-prefix=PLAIN --implicit-check-not=__tls_base --implicit-check-not=@TLSREL
; RUN: sed 's/^; DEFINITION: //' %s | opt -passes=cj-wasm-roots,verify -S | FileCheck %s --check-prefix=LINKED
; RUN: opt -mtriple=wasm32-unknown-emscripten -passes=cj-wasm-roots -S %s | FileCheck %s --check-prefix=SKIP --implicit-check-not=__cj_root_top
; RUN: opt -mtriple=wasm64-unknown-unknown -passes=cj-wasm-roots -S %s | FileCheck %s --check-prefix=SKIP --implicit-check-not=__cj_root_top

target datalayout = "e-m:e-p:32:32-p1:32:32-i64:64-n32:64-S128-ni:1"
target triple = "wasm32-unknown-unknown"

; A linked runtime may define __cj_root_top as a frame pointer.
; DEFINITION: %Frame = type { i8* }
; DEFINITION: @__cj_root_top = global %Frame* null
; LINKED: @__cj_root_top = thread_local(localexec) global %Frame* null

declare void @collect()
declare void @use(i8 addrspace(1)*)

define void @live(i8 addrspace(1)* %p) gc "cangjie" {
entry:
  call void @collect()
  call void @use(i8 addrspace(1)* %p)
  ret void
}

; IR: @__cj_root_top = external thread_local(localexec) global i8*
; IR-LABEL: define void @live(
; IR: %wasm.root.prev = load i8*, i8** @__cj_root_top
; IR: store i8* {{.*}}, i8** @__cj_root_top
; IR: call void @collect()
; IR: store i8* %wasm.root.prev, i8** @__cj_root_top
; TLS-LABEL: live:
; TLS-DAG: global.get __tls_base
; TLS-DAG: i32.const __cj_root_top@TLSREL
; PLAIN-LABEL: live:
; PLAIN: i32.load __cj_root_top
; PLAIN: i32.store __cj_root_top
; SKIP-LABEL: define void @live(
