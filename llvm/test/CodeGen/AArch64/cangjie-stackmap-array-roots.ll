; RUN: llc -mtriple=aarch64-linux-gnu -verify-machineinstrs < %s -o %t
; RUN: FileCheck %s --check-prefix=ASM < %t
; RUN: FileCheck %s --check-prefix=MAP < %t

; Slot offsets are relative to x29. The address passed to @callee is the start
; of the alloca, so each expected offset is that address plus the field offset.

declare void @callee(ptr)
declare void @llvm.memset.p0.i64(ptr, i8, i64, i1)
declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)

; Only the GC pointer after the native array is a root.
; ASM-LABEL: {{^}}mixed_native_array:
; ASM:         add x29, sp, #32
; ASM:         add x0, sp, #8
; ASM:         bl callee
; MAP-LABEL: .Lstack_map.mixed_native_array:
; MAP:         #SlotsNums: 1{{$}}
; MAP-NEXT:    BaseOffset: -8, SlotBits: 0x1[ -8 ]{{$}}
define void @mixed_native_array() gc "cangjie" {
  %a = alloca { [2 x ptr], ptr addrspace(1) }, align 8
  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 24, i1 false)
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %a, i32 0, i32 0) ["struct-live"(ptr %a)]
  ret void
}

; Nested native arrays hold no roots either.
; ASM-LABEL: {{^}}native_nested_array:
; ASM:         add x29, sp, #48
; ASM:         mov x0, sp
; ASM:         bl callee
; MAP-LABEL: .Lstack_map.native_nested_array:
; MAP:         #SlotsNums: 1{{$}}
; MAP-NEXT:    BaseOffset: -16, SlotBits: 0x1[ -16 ]{{$}}
define void @native_nested_array() gc "cangjie" {
  %a = alloca { [2 x [2 x ptr]], ptr addrspace(1) }, align 8
  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 40, i1 false)
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %a, i32 0, i32 0) ["struct-live"(ptr %a)]
  ret void
}

; Every element of a nested GC pointer array is a root.
; ASM-LABEL: {{^}}nested_gc_array:
; ASM:         add x29, sp, #32
; ASM:         mov x0, sp
; ASM:         bl callee
; MAP-LABEL: .Lstack_map.nested_gc_array:
; MAP:         #SlotsNums: 1{{$}}
; MAP-NEXT:    BaseOffset: -8, SlotBits: 0xf[ -8 -16 -24 -32 ]{{$}}
define void @nested_gc_array() gc "cangjie" {
  %a = alloca { [2 x [2 x ptr addrspace(1)]] }, align 8
  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 32, i1 false)
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %a, i32 0, i32 0) ["struct-live"(ptr %a)]
  ret void
}

; An array alloca is scanned like a struct alloca.
; ASM-LABEL: {{^}}bare_gc_array:
; ASM:         add x29, sp, #16
; ASM:         mov x0, sp
; ASM:         bl callee
; MAP-LABEL: .Lstack_map.bare_gc_array:
; MAP:         #SlotsNums: 1{{$}}
; MAP-NEXT:    BaseOffset: -8, SlotBits: 0x3[ -8 -16 ]{{$}}
define void @bare_gc_array() gc "cangjie" {
  %a = alloca [2 x ptr addrspace(1)], align 8
  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 16, i1 false)
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %a, i32 0, i32 0) ["struct-live"(ptr %a)]
  ret void
}

; A native array alloca has no roots.
; ASM-LABEL: {{^}}bare_native_array:
; ASM:         add x29, sp, #16
; ASM:         mov x0, sp
; ASM:         bl callee
; MAP-LABEL: .Lstack_map.bare_native_array:
; MAP:         #SlotsNums: 0{{$}}
define void @bare_native_array() gc "cangjie" {
  %a = alloca [2 x ptr], align 8
  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 16, i1 false)
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %a, i32 0, i32 0) ["struct-live"(ptr %a)]
  ret void
}

; A single live element of an array alloca.
; ASM-LABEL: {{^}}bare_gc_array_element:
; ASM:         add x29, sp, #16
; ASM:         mov x0, sp
; ASM:         bl callee
; MAP-LABEL: .Lstack_map.bare_gc_array_element:
; MAP:         #SlotsNums: 1{{$}}
; MAP-NEXT:    BaseOffset: -8, SlotBits: 0x1[ -8 ]{{$}}
define void @bare_gc_array_element() gc "cangjie" {
  %a = alloca [2 x ptr addrspace(1)], align 8
  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 16, i1 false)
  %e = getelementptr inbounds i8, ptr %a, i64 8
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %a, i32 0, i32 0) ["struct-live"(ptr %e)]
  ret void
}

; Only the GC field of each struct element is a root.
; ASM-LABEL: {{^}}struct_array:
; ASM:         add x29, sp, #32
; ASM:         mov x0, sp
; ASM:         bl callee
; MAP-LABEL: .Lstack_map.struct_array:
; MAP:         #SlotsNums: 1{{$}}
; MAP-NEXT:    BaseOffset: -8, SlotBits: 0x5[ -8 -24 ]{{$}}
define void @struct_array() gc "cangjie" {
  %a = alloca [2 x { ptr, ptr addrspace(1) }], align 8
  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 32, i1 false)
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %a, i32 0, i32 0) ["struct-live"(ptr %a)]
  ret void
}

; The stride of each dimension includes the struct tail padding.
; ASM-LABEL: {{^}}nested_struct_array:
; ASM:         add x29, sp, #64
; ASM:         mov x0, sp
; ASM:         bl callee
; MAP-LABEL: .Lstack_map.nested_struct_array:
; MAP:         #SlotsNums: 1{{$}}
; MAP-NEXT:    BaseOffset: -16, SlotBits: 0x55[ -16 -32 -48 -64 ]{{$}}
define void @nested_struct_array() gc "cangjie" {
  %a = alloca [2 x [2 x { ptr addrspace(1), i32 }]], align 8
  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 64, i1 false)
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %a, i32 0, i32 0) ["struct-live"(ptr %a)]
  ret void
}

; A zero-length array contributes no roots; only the following GC pointer is a root.
; ASM-LABEL: {{^}}zero_len_array:
; ASM:         add x29, sp, #16
; ASM:         add x0, sp, #8
; ASM:         bl callee
; MAP-LABEL: .Lstack_map.zero_len_array:
; MAP:         #SlotsNums: 1{{$}}
; MAP-NEXT:    BaseOffset: -8, SlotBits: 0x1[ -8 ]{{$}}
define void @zero_len_array() gc "cangjie" {
  %a = alloca { [0 x ptr addrspace(1)], ptr addrspace(1) }, align 8
  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 8, i1 false)
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %a, i32 0, i32 0) ["struct-live"(ptr %a)]
  ret void
}

; A live element of a static array-count alloca is within the full allocation size.
; ASM-LABEL: {{^}}static_count_alloca_element:
; ASM:         add x29, sp, #16
; ASM:         mov x0, sp
; ASM:         bl callee
; MAP-LABEL: .Lstack_map.static_count_alloca_element:
; MAP:         #SlotsNums: 1{{$}}
; MAP-NEXT:    BaseOffset: -8, SlotBits: 0x1[ -8 ]{{$}}
define void @static_count_alloca_element() gc "cangjie" {
  %a = alloca ptr addrspace(1), i32 2, align 8
  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 16, i1 false)
  %e = getelementptr inbounds i8, ptr %a, i64 8
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %a, i32 0, i32 0) ["struct-live"(ptr %e)]
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
