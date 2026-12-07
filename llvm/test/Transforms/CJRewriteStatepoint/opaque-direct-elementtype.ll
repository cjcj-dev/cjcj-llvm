; RUN: opt -opaque-pointers -passes=cj-rewrite-statepoint -verify-each -S %s | FileCheck %s --check-prefixes=DIRECT-CALL,DIRECT-INVOKE,INDIRECT,ATTRS
; RUN: opt -opaque-pointers=0 -passes=cj-rewrite-statepoint -verify-each -S %s | FileCheck %s --check-prefix=TYPED

declare void @callee(i32)
declare i32 @personality(...)

define void @direct_call(i32 %arg) gc "cangjie" {
; DIRECT-CALL-LABEL: define void @direct_call(
; DIRECT-CALL: call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr elementtype(void (i32)) @callee, i32 1, i32 0, i32 %arg)
; TYPED-LABEL: define void @direct_call(
; TYPED: call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, void (i32)* @callee, i32 1, i32 0, i32 %arg)
  call void @callee(i32 %arg)
  ret void
}

define void @direct_invoke(i32 %arg) gc "cangjie" personality i32 (...)* @personality {
; DIRECT-INVOKE-LABEL: define void @direct_invoke(
; DIRECT-INVOKE: invoke token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr elementtype(void (i32)) @callee, i32 1, i32 0, i32 %arg)
  invoke void @callee(i32 %arg) to label %normal unwind label %unwind

normal:
  ret void

unwind:
  %pad = landingpad token cleanup
  resume token %pad
}

define void @indirect_call(void (i32)* %fn, i32 %arg) gc "cangjie" {
; INDIRECT-LABEL: define void @indirect_call(
; INDIRECT: call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr elementtype(void (i32)) %fn, i32 1, i32 0, i32 %arg)
  call void %fn(i32 %arg)
  ret void
}

define void @indirect_invoke(void (i32)* %fn, i32 %arg) gc "cangjie" personality i32 (...)* @personality {
; INDIRECT-LABEL: define void @indirect_invoke(
; INDIRECT: invoke token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr elementtype(void (i32)) %fn, i32 1, i32 0, i32 %arg)
  invoke void %fn(i32 %arg) to label %normal unwind label %unwind

normal:
  ret void

unwind:
  %pad = landingpad token cleanup
  resume token %pad
}

define void @direct_call_with_attributes(i32 %arg) gc "cangjie" {
; ATTRS-LABEL: define void @direct_call_with_attributes(
; ATTRS: call token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr elementtype(void (i32)) @callee, i32 1, i32 0, i32 noundef %arg) #[[NOUNWIND:[0-9]+]]
  call void @callee(i32 noundef %arg) nounwind
  ret void
}

; ATTRS: attributes #[[NOUNWIND]] = { nounwind }
