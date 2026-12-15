; REQUIRES: x86-registered-target
; RUN: llc -mtriple=x86_64-unknown-linux-gnu -cangjie-pipeline -O0 -stop-after=finalize-isel %s -o - | FileCheck %s

; Under --cangjie-pipeline, argument copy elision should be disabled only for
; allocas whose type contains a GC pointer (addrspace(1)), not for pointer-free
; value structs.

%PlainStruct = type { i64 }
%GCStruct = type { i8 addrspace(1)* }

declare void @use_plain(%PlainStruct*)
declare void @use_gc(%GCStruct*)

; Positive: %PlainStruct has no GC pointer, so the stack-passed 7th argument
; elides the local alloca copy and leaves `stack: []` (reusing %fixed-stack.0).
; CHECK-LABEL: name: elide_plain_struct
; CHECK:       stack:           []
define void @elide_plain_struct(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, %PlainStruct %s) gc "cangjie" {
entry:
  %slot = alloca %PlainStruct, align 8
  store %PlainStruct %s, %PlainStruct* %slot, align 8
  call void @use_plain(%PlainStruct* %slot)
  ret void
}

; Negative: %GCStruct contains an addrspace(1) GC pointer, so argument copy
; elision MUST remain disabled (local alloca %slot stays in `stack:`).
; CHECK-LABEL: name: keep_gc_struct
; CHECK:       stack:
; CHECK-NEXT:  - { id: 0, name: slot, type: default
define void @keep_gc_struct(i64 %a0, i64 %a1, i64 %a2, i64 %a3, i64 %a4, i64 %a5, %GCStruct %s) gc "cangjie" {
entry:
  %slot = alloca %GCStruct, align 8
  store %GCStruct %s, %GCStruct* %slot, align 8
  call void @use_gc(%GCStruct* %slot)
  ret void
}
