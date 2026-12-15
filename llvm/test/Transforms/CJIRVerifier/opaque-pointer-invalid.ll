; RUN: split-file %s %t
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/gc-as.ll 2>&1 | FileCheck %s --check-prefixes=GC,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/sret-as.ll 2>&1 | FileCheck %s --check-prefixes=SRET,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/unknown-agg.ll 2>&1 | FileCheck %s --check-prefixes=UNKNOWN,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/layout.ll 2>&1 | FileCheck %s --check-prefixes=LAYOUT,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/root.ll 2>&1 | FileCheck %s --check-prefixes=ROOT,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/malformed-agg.ll 2>&1 | FileCheck %s --check-prefixes=MALFORMED,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/missing-init.ll 2>&1 | FileCheck %s --check-prefixes=INIT,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/ref-slot.ll 2>&1 | FileCheck %s --check-prefixes=REFSLOT,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/native-result.ll 2>&1 | FileCheck %s --check-prefixes=NATIVERESULT,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/array-layout.ll 2>&1 | FileCheck %s --check-prefixes=ARRAYLAYOUT,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/heap-range.ll 2>&1 | FileCheck %s --check-prefixes=HEAPRANGE,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/byval-root.ll 2>&1 | FileCheck %s --check-prefixes=BYVALROOT,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/no-ref-layout.ll 2>&1 | FileCheck %s --check-prefixes=NOREFLAYOUT,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/scalar-cast.ll 2>&1 | FileCheck %s --check-prefixes=SCALARCAST,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/stack-byte.ll 2>&1 | FileCheck %s --check-prefixes=BYTE,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/malloc_array_memcpy.ll 2>&1 | FileCheck %s --check-prefixes=ARRAYMEMCPY,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/dynamic_array_memcpy.ll 2>&1 | FileCheck %s --check-prefixes=DYNARRAY,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/plain_array_dst.ll 2>&1 | FileCheck %s --check-prefixes=PLAINDST,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/plain_array_src.ll 2>&1 | FileCheck %s --check-prefixes=PLAINSRC,ABORT
; RUN: not --crash opt -opaque-pointers -passes=cj-ir-verifier -disable-output %t/bitcast_barrier.ll 2>&1 | FileCheck %s --check-prefixes=CASTBARRIER,ABORT

; ARRAYMEMCPY: Bare memcpy/memmove of reference payload must use
; ARRAYMEMCPY: in function malloc_array_memcpy
; DYNARRAY: Bare memcpy/memmove of reference payload must use
; DYNARRAY: in function dynamic_array_memcpy
; PLAINDST: Reference array copy requires addrspace(1) elements.
; PLAINDST: in function plain_array_dst
; PLAINSRC: Reference array copy requires addrspace(1) elements.
; PLAINSRC: in function plain_array_src
; CASTBARRIER: Struct barrier AggType disagrees with operand layout.
; CASTBARRIER: in function bitcast_barrier
; BYTE: Store disagrees with the GC slots in stack storage.
; BYTE: in function stack_byte
; REFSLOT: Reference barrier requires an addrspace(1) reference slot.
; REFSLOT: in function ref_slot
; NATIVERESULT: CJ_MCC_NewObject requires native TypeInfo and a managed result.
; NATIVERESULT: in function native_result
; ARRAYLAYOUT: Array copy GEP disagrees with the known array layout.
; ARRAYLAYOUT: in function array_layout
; HEAPRANGE: Bare memcpy/memmove of reference payload must use
; HEAPRANGE: in function heap_range
; BYVALROOT: Bare memcpy/memmove of reference payload must use
; BYVALROOT: in function byval_root
; NOREFLAYOUT: AggType disagrees with operand layout.
; NOREFLAYOUT: in function no_ref_layout
; SCALARCAST: Addrspacecast can only be used for struct* or array* conversion.
; SCALARCAST: in function scalar_cast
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
!0 = !{%A undef}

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

;--- ref-slot.ll
%R = type { ptr }
define void @ref_slot(ptr addrspace(1) %base, ptr addrspace(1) %ref) gc "cangjie" {
  %slot = getelementptr %R, ptr addrspace(1) %base, i32 0, i32 0
  call void (ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...) @llvm.cj.gcwrite.ref(ptr addrspace(1) %ref, ptr addrspace(1) %base, ptr addrspace(1) %slot)
  ret void
}
declare void @llvm.cj.gcwrite.ref(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ...)

;--- native-result.ll
define ptr @native_result(ptr %typeinfo) gc "cangjie" {
  %obj = call ptr @CJ_MCC_NewObject(ptr %typeinfo, i32 16)
  ret ptr %obj
}
declare ptr @CJ_MCC_NewObject(ptr, i32)

;--- array-layout.ll
%ArrayBase = type { ptr, i64 }
%ArrayLayout.Refs = type { %ArrayBase, [0 x ptr addrspace(1)] }
%ArrayLayout.Plain = type { %ArrayBase, [0 x i64] }
@layout = external global %ArrayLayout.Refs
@ti = external global i8, !RelatedType !0
define void @array_layout(i64 %n) gc "cangjie" {
  %array = call ptr addrspace(1) @llvm.cj.malloc.array(ptr @ti, i64 %n, i64 8)
  %slot = getelementptr %ArrayLayout.Plain, ptr addrspace(1) %array, i64 0, i32 1, i64 0
  %tmp = alloca i64
  call void @llvm.memcpy.p0.p1.i64(ptr %tmp, ptr addrspace(1) %slot, i64 8, i1 false)
  ret void
}
declare ptr addrspace(1) @llvm.cj.malloc.array(ptr, i64, i64)
declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)
!0 = !{%ArrayLayout.Refs undef}

;--- heap-range.ll
%R = type { ptr addrspace(1) }
@layout = external global %R
@ti = external global i8, !RelatedType !0
define void @heap_range() gc "cangjie" {
  %obj = call ptr addrspace(1) @llvm.cj.malloc.object(ptr @ti, i32 8)
  %payload = getelementptr ptr, ptr addrspace(1) %obj, i32 1
  %tmp = alloca i64
  call void @llvm.memcpy.p0.p1.i64(ptr %tmp, ptr addrspace(1) %payload, i64 8, i1 false)
  ret void
}
declare ptr addrspace(1) @llvm.cj.malloc.object(ptr, i32)
declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)
!0 = !{%R undef}

;--- byval-root.ll
%R = type { ptr addrspace(1) }
define void @byval_root(ptr noalias byval(%R) %src) gc "cangjie" {
  %tmp = alloca %R
  call void @llvm.cj.memset(ptr %tmp, i8 0, i64 8, i1 false)
  call void @llvm.memcpy.p0.p0.i64(ptr %tmp, ptr %src, i64 8, i1 false)
  ret void
}
declare void @llvm.cj.memset(ptr, i8, i64, i1)
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)

;--- no-ref-layout.ll
%R = type { ptr addrspace(1) }
%Plain = type { i64 }
@src = external global %R
@dst = external global %Plain
define void @no_ref_layout() gc "cangjie" {
  %bytes = getelementptr i8, ptr @src, i64 0
  call void @llvm.cj.copy.no.ref.struct(ptr @dst, ptr %bytes, i64 8), !AggType !0
  ret void
}
declare void @llvm.cj.copy.no.ref.struct(ptr, ptr, i64)
!0 = !{%Plain undef}

;--- scalar-cast.ll
define void @scalar_cast() gc "cangjie" {
  %scalar = alloca i64
  %ref = addrspacecast ptr %scalar to ptr addrspace(1)
  call void @consume(ptr addrspace(1) %ref)
  ret void
}
declare void @consume(ptr addrspace(1))

;--- stack-byte.ll
%R = type { ptr addrspace(1) }
define void @stack_byte() gc "cangjie" {
  %slot = alloca %R
  call void @llvm.cj.memset(ptr %slot, i8 0, i64 8, i1 false)
  store i8 1, ptr %slot
  ret void
}
declare void @llvm.cj.memset(ptr, i8, i64, i1)

;--- malloc_array_memcpy.ll
%ArrayBase = type { ptr, i64 }
%ArrayLayout.Refs = type { %ArrayBase, [0 x ptr addrspace(1)] }
@layout = external global %ArrayLayout.Refs
@ti = external global i8, !RelatedType !0
define void @malloc_array_memcpy(i64 %count, ptr %dst) gc "cangjie" {
  %arr = call ptr addrspace(1) @llvm.cj.malloc.array(ptr @ti, i64 %count, i64 8)
  %src = getelementptr i8, ptr addrspace(1) %arr, i64 16
  call void @llvm.memcpy.p0.p1.i64(ptr %dst, ptr addrspace(1) %src, i64 8, i1 false)
  ret void
}
declare ptr addrspace(1) @llvm.cj.malloc.array(ptr, i64, i64)
declare void @llvm.memcpy.p0.p1.i64(ptr, ptr addrspace(1), i64, i1)
!0 = !{%ArrayLayout.Refs undef}

;--- dynamic_array_memcpy.ll
%Record = type { i64, ptr addrspace(1) }
%ArrayBase = type { ptr, i64 }
%ArrayLayout.Records = type { %ArrayBase, [0 x %Record] }
@layout = external global %ArrayLayout.Records
@ti = external global i8, !RelatedType !0
define void @dynamic_array_memcpy(i64 %count, i64 %offset, i64 %size, ptr %src) gc "cangjie" {
  %arr = call ptr addrspace(1) @llvm.cj.malloc.array(ptr @ti, i64 %count, i64 16)
  %dst = getelementptr i8, ptr addrspace(1) %arr, i64 %offset
  call void @llvm.memcpy.p1.p0.i64(ptr addrspace(1) %dst, ptr %src, i64 %size, i1 false)
  ret void
}
declare ptr addrspace(1) @llvm.cj.malloc.array(ptr, i64, i64)
declare void @llvm.memcpy.p1.p0.i64(ptr addrspace(1), ptr, i64, i1)
!0 = !{%ArrayLayout.Records undef}

;--- plain_array_dst.ll
%ArrayBase = type { ptr, i64 }
%ArrayLayout.Plain = type { %ArrayBase, [0 x i64] }
@layout = external global %ArrayLayout.Plain
@ti = external global i8, !RelatedType !0
define void @plain_array_dst(ptr addrspace(1) %other, ptr addrspace(1) %data) gc "cangjie" {
  %arr = call ptr addrspace(1) @llvm.cj.malloc.array(ptr @ti, i64 2, i64 8)
  %slot = getelementptr i8, ptr addrspace(1) %arr, i64 16
  call void @llvm.cj.array.copy.ref.i64(ptr addrspace(1) %arr, ptr addrspace(1) %slot, ptr addrspace(1) %other, ptr addrspace(1) %data, i64 8)
  ret void
}
declare ptr addrspace(1) @llvm.cj.malloc.array(ptr, i64, i64)
declare void @llvm.cj.array.copy.ref.i64(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), i64)
!0 = !{%ArrayLayout.Plain undef}

;--- plain_array_src.ll
%ArrayBase = type { ptr, i64 }
%ArrayLayout.Plain = type { %ArrayBase, [0 x i64] }
@layout = external global %ArrayLayout.Plain
@ti = external global i8, !RelatedType !0
define void @plain_array_src(ptr addrspace(1) %other, ptr addrspace(1) %data) gc "cangjie" {
  %arr = call ptr addrspace(1) @llvm.cj.malloc.array(ptr @ti, i64 2, i64 8)
  %slot = getelementptr i8, ptr addrspace(1) %arr, i64 16
  call void @llvm.cj.array.copy.ref.i64(ptr addrspace(1) %other, ptr addrspace(1) %data, ptr addrspace(1) %arr, ptr addrspace(1) %slot, i64 8)
  ret void
}
declare ptr addrspace(1) @llvm.cj.malloc.array(ptr, i64, i64)
declare void @llvm.cj.array.copy.ref.i64(ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), ptr addrspace(1), i64)
!0 = !{%ArrayLayout.Plain undef}

;--- bitcast_barrier.ll
%Record = type { ptr addrspace(1) }
%Plain = type { i64, i64 }
@record = global %Record zeroinitializer
define void @bitcast_barrier(ptr %base) gc "cangjie" {
  %field = getelementptr %Plain, ptr %base, i32 0, i32 1
  %src = bitcast ptr %field to ptr
  call void @llvm.cj.gcwrite.static.struct(ptr @record, ptr %src, i64 8), !AggType !0
  ret void
}
declare void @llvm.cj.gcwrite.static.struct(ptr, ptr, i64)
!0 = !{%Record undef}
