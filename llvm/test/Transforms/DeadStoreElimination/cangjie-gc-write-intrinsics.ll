; RUN: opt -passes=dse -S < %s | FileCheck %s

; The Cangjie write intrinsics are willreturn, so DSE can consider them for
; removal. The stack map scans a slot that can hold GC pointers at safepoints
; which DSE does not see as reads, so the writes to such a slot must stay.

%S = type { i64, ptr addrspace(1) }
%P = type { i64, i64 }

declare void @llvm.cj.memset.p0(ptr, i8, i64, i1)
declare void @llvm.cj.gcread.struct.i64(ptr, ptr addrspace(1), ptr addrspace(1), i64)
declare void @llvm.cj.gcread.static.struct.i64(ptr, ptr, i64)
declare void @llvm.cj.gcwrite.static.struct.i64(ptr, ptr, i64)
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)
; A safepoint that does not touch memory DSE knows about.
declare void @safepoint() memory(none) nounwind willreturn
declare void @use(ptr)

; CHECK-LABEL: @memset_gc_slot(
; CHECK:         call void @llvm.cj.memset.p0(ptr {{.*}}%a, i8 0, i64 16, i1 false)
; CHECK-NEXT:    call void @safepoint()
; CHECK-NEXT:    call void @llvm.cj.gcread.struct.i64(
define void @memset_gc_slot(ptr addrspace(1) %o, ptr addrspace(1) %f) gc "cangjie" {
  %a = alloca %S
  call void @llvm.cj.memset.p0(ptr %a, i8 0, i64 16, i1 false)
  call void @safepoint()
  call void @llvm.cj.gcread.struct.i64(ptr %a, ptr addrspace(1) %o, ptr addrspace(1) %f, i64 16)
  call void @use(ptr %a)
  ret void
}

; Raw storage does not show whether it holds GC pointers.
; CHECK-LABEL: @memset_raw_slot(
; CHECK:         call void @llvm.cj.memset.p0(
; CHECK-NEXT:    call void @safepoint()
; CHECK-NEXT:    call void @llvm.cj.memset.p0(
define void @memset_raw_slot() gc "cangjie" {
  %a = alloca [16 x i8], align 8
  call void @llvm.cj.memset.p0(ptr %a, i8 0, i64 16, i1 false)
  call void @safepoint()
  call void @llvm.cj.memset.p0(ptr %a, i8 0, i64 16, i1 false)
  call void @use(ptr %a)
  ret void
}

; CHECK-LABEL: @struct_reads_gc_slot(
; CHECK:         call void @llvm.cj.gcread.struct.i64(
; CHECK-NEXT:    call void @safepoint()
; CHECK-NEXT:    call void @llvm.cj.gcread.static.struct.i64(
; CHECK-NEXT:    call void @safepoint()
; CHECK-NEXT:    store
define void @struct_reads_gc_slot(ptr addrspace(1) %o, ptr addrspace(1) %f, ptr %g) gc "cangjie" {
  %a = alloca %S
  call void @llvm.cj.gcread.struct.i64(ptr %a, ptr addrspace(1) %o, ptr addrspace(1) %f, i64 16)
  call void @safepoint()
  call void @llvm.cj.gcread.static.struct.i64(ptr %a, ptr %g, i64 16)
  call void @safepoint()
  store %S zeroinitializer, ptr %a
  call void @use(ptr %a)
  ret void
}

; Heap and global writes are kept.
; CHECK-LABEL: @heap_and_global_writes(
; CHECK-COUNT-2: call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(
; CHECK-COUNT-2: call void @llvm.cj.gcwrite.static.struct.i64(
define void @heap_and_global_writes(ptr addrspace(1) %v, ptr addrspace(1) %o, ptr addrspace(1) %f, ptr %g, ptr noalias %s) gc "cangjie" {
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) null, ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @llvm.cj.gcwrite.static.struct.i64(ptr %g, ptr %s, i64 16)
  call void @llvm.cj.gcwrite.static.struct.i64(ptr %g, ptr %s, i64 16)
  ret void
}

; Without GC pointers the first write is dead.
; CHECK-LABEL: @memset_plain_slot(
; CHECK-NEXT:    %a = alloca %P
; CHECK-NEXT:    call void @safepoint()
; CHECK-NEXT:    call void @llvm.cj.memset.p0(ptr {{.*}}%a, i8 1, i64 16, i1 false)
define void @memset_plain_slot() gc "cangjie" {
  %a = alloca %P
  call void @llvm.cj.memset.p0(ptr %a, i8 0, i64 16, i1 false)
  call void @safepoint()
  call void @llvm.cj.memset.p0(ptr %a, i8 1, i64 16, i1 false)
  call void @use(ptr %a)
  ret void
}

; As with llvm.memset, a volatile write is not removable.
; CHECK-LABEL: @volatile_memset_plain_slot(
; CHECK:         call void @llvm.cj.memset.p0(ptr {{.*}}%a, i8 0, i64 16, i1 true)
; CHECK-NEXT:    call void @llvm.cj.memset.p0(ptr {{.*}}%a, i8 1, i64 16, i1 false)
define void @volatile_memset_plain_slot() gc "cangjie" {
  %a = alloca %P
  call void @llvm.cj.memset.p0(ptr %a, i8 0, i64 16, i1 true)
  call void @llvm.cj.memset.p0(ptr %a, i8 1, i64 16, i1 false)
  call void @use(ptr %a)
  ret void
}
