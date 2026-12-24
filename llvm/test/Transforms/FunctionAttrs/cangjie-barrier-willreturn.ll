; RUN: opt -passes=function-attrs -S < %s | FileCheck %s --check-prefix=ATTRS
; RUN: opt -passes=dce -S < %s | FileCheck %s --check-prefix=DCE

; The Cangjie GC access intrinsics always return. The runtime entries never
; throw, and at most wait for a GC worker to finish a page. A caller made only
; of them returns as well, and a reference read without uses is dead.

declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)
declare void @llvm.cj.gcwrite.struct.p1.i64(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), i64)
declare void @llvm.cj.gcwrite.static.ref(ptr addrspace(1), ptr)
declare void @llvm.cj.gcwrite.static.struct.i64(ptr, ptr, i64)
declare ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1), ptr addrspace(1))
declare ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1), ptr addrspace(1))
declare void @llvm.cj.gcread.struct.i64(ptr, ptr addrspace(1), ptr addrspace(1), i64)
declare ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr)
declare void @llvm.cj.gcread.static.struct.i64(ptr, ptr, i64)
declare void @llvm.cj.memset.p0(ptr, i8, i64, i1)
declare void @llvm.cj.array.copy.ref.i64(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), i64)
declare void @llvm.cj.array.copy.struct.i64(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), i64)
declare void @opaque() nounwind

; ATTRS: define void @writes({{.*}} #[[WRITES:[0-9]+]] gc "cangjie"
define void @writes(ptr addrspace(1) %v, ptr addrspace(1) %o, ptr addrspace(1) %f, ptr %g, ptr %s) gc "cangjie" {
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %v, ptr addrspace(1) %o, ptr addrspace(1) %f)
  call void @llvm.cj.gcwrite.struct.p1.i64(ptr addrspace(1) %o, ptr addrspace(1) %f, ptr addrspace(1) %v, i64 16)
  call void @llvm.cj.gcwrite.static.ref(ptr addrspace(1) %v, ptr %g)
  call void @llvm.cj.gcwrite.static.struct.i64(ptr %g, ptr %s, i64 16)
  call void @llvm.cj.array.copy.ref.i64(ptr addrspace(1) %o, ptr addrspace(1) %f, ptr addrspace(1) %v, ptr addrspace(1) %v, i64 16)
  call void @llvm.cj.array.copy.struct.i64(ptr addrspace(1) %o, ptr addrspace(1) %f, ptr addrspace(1) %v, ptr addrspace(1) %v, i64 16)
  call void @llvm.cj.memset.p0(ptr %s, i8 0, i64 16, i1 false)
  ret void
}

; ATTRS: define void @struct_reads({{.*}} #[[WRITES]] gc "cangjie"
define void @struct_reads(ptr %d, ptr addrspace(1) %o, ptr addrspace(1) %f, ptr %g) gc "cangjie" {
  call void @llvm.cj.gcread.struct.i64(ptr %d, ptr addrspace(1) %o, ptr addrspace(1) %f, i64 16)
  call void @llvm.cj.gcread.static.struct.i64(ptr %d, ptr %g, i64 16)
  ret void
}

; ATTRS: define void @unused_ref_reads({{.*}} #[[RREADS:[0-9]+]] gc "cangjie"
; DCE-LABEL:  define void @unused_ref_reads(
; DCE-NEXT:     ret void
define void @unused_ref_reads(ptr addrspace(1) %o, ptr addrspace(1) %f, ptr %g) gc "cangjie" {
  %a = call ptr addrspace(1) @llvm.cj.gcread.ref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  %b = call ptr addrspace(1) @llvm.cj.gcread.weakref(ptr addrspace(1) %o, ptr addrspace(1) %f)
  %c = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr %g)
  ret void
}

; An arbitrary callee still blocks the inference.
; ATTRS: define void @calls_opaque({{.*}} #[[OPAQUE:[0-9]+]] gc "cangjie"
define void @calls_opaque(ptr %s) gc "cangjie" {
  call void @llvm.cj.memset.p0(ptr %s, i8 0, i64 16, i1 false)
  call void @opaque()
  ret void
}

; A volatile cj.memset is not guaranteed to return, like a volatile memset. A
; flag that is not a constant has to be treated as volatile.
; ATTRS: define void @volatile_memset({{.*}}) #[[VOLATILE:[0-9]+]] gc "cangjie"
define void @volatile_memset(ptr %s) gc "cangjie" {
  call void @llvm.cj.memset.p0(ptr %s, i8 0, i64 16, i1 true)
  ret void
}

; ATTRS: define void @maybe_volatile_memset({{.*}}) #[[VOLATILE]] gc "cangjie"
define void @maybe_volatile_memset(ptr %s, i1 %v) gc "cangjie" {
  call void @llvm.cj.memset.p0(ptr %s, i8 0, i64 16, i1 %v)
  ret void
}

; ATTRS-DAG: attributes #[[WRITES]] = { {{.*}}willreturn
; ATTRS-DAG: attributes #[[RREADS]] = { {{.*}}willreturn
; ATTRS-DAG: attributes #[[OPAQUE]] = { nounwind }
; ATTRS-DAG: attributes #[[VOLATILE]] = { nounwind memory(argmem: write, inaccessiblemem: readwrite) }
