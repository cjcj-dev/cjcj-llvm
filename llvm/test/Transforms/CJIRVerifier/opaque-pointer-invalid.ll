; RUN: split-file %s %t
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/gc-as.ll 2>&1 | FileCheck %s --check-prefixes=GC,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/sret-as.ll 2>&1 | FileCheck %s --check-prefixes=SRET,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/unknown-agg.ll 2>&1 | FileCheck %s --check-prefixes=UNKNOWN,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/layout.ll 2>&1 | FileCheck %s --check-prefixes=LAYOUT,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/root.ll 2>&1 | FileCheck %s --check-prefixes=ROOT,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/malformed-agg.ll 2>&1 | FileCheck %s --check-prefixes=MALFORMED,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/missing-init.ll 2>&1 | FileCheck %s --check-prefixes=INIT,ABORT

; MALFORMED: AggType
; MALFORMED: in function malformed_layout
; INIT: Missing cj.memset in allocation of structure.
; INIT: in function uninitialized_record
; GC: The base pointer should be i8 addrspace(1)*
; GC: in function bad_base
; SRET: in function managed_result_slot
; UNKNOWN: AggType
; UNKNOWN: in function unresolved_layout
; LAYOUT: AggType
; LAYOUT: in function wrong_gc_slot
; ROOT: Bare memcpy/memmove of reference payload must use
; ROOT: in function unregistered_result
; ABORT: LLVM ERROR: Broken function found, compilation aborted

;--- gc-as.ll
define void @bad_base(ptr addrspace(1) %this, ptr %base) "record_mut" gc "cangjie" {
  ret void
}

;--- sret-as.ll
%R = type { ptr addrspace(1) }
define void @managed_result_slot(ptr addrspace(1) noalias sret(%R) %result) gc "cangjie" {
  ret void
}

;--- unknown-agg.ll
define void @unresolved_layout(ptr %dst, ptr %src) gc "cangjie" {
  call void @llvm.cj.gcwrite.static.struct(ptr %dst, ptr %src, i64 8), !AggType !0
  ret void
}
declare void @llvm.cj.gcwrite.static.struct(ptr, ptr, i64)
!0 = !{!"Missing"}

;--- layout.ll
%A = type { ptr addrspace(1), i64 }
%B = type { i64, ptr addrspace(1) }
@dest = global %A zeroinitializer
@source = global %B zeroinitializer
define void @wrong_gc_slot() gc "cangjie" {
  call void @llvm.cj.gcwrite.static.struct(ptr @dest, ptr @source, i64 16), !AggType !0
  ret void
}
declare void @llvm.cj.gcwrite.static.struct(ptr, ptr, i64)
!0 = !{!"A"}

;--- root.ll
%R = type { ptr addrspace(1) }
define void @unregistered_result(ptr sret(%R) %result) gc "cangjie" {
  %src = alloca %R
  call void @llvm.cj.memset(ptr %src, i8 0, i64 8, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %result, ptr %src, i64 8, i1 false)
  ret void
}
declare void @llvm.cj.memset(ptr, i8, i64, i1)
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)

;--- malformed-agg.ll
define void @malformed_layout(ptr %dst, ptr %src) gc "cangjie" {
  call void @llvm.cj.gcread.static.struct(ptr %dst, ptr %src, i64 8), !AggType !0
  ret void
}
declare void @llvm.cj.gcread.static.struct(ptr, ptr, i64)
!0 = !{i32 7}

;--- missing-init.ll
%R = type { ptr addrspace(1) }
define void @uninitialized_record() gc "cangjie" {
  %slot = alloca %R
  ret void
}
