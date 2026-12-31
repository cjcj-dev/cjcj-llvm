; RUN: llc -mtriple=x86_64-unknown-linux-gnu -function-sections -O0 -verify-machineinstrs < %s | FileCheck %s

$verbatim_comdat = comdat any
$comdat_init = comdat any

@vec_global = global { i64, <2 x ptr addrspace(1)> } zeroinitializer #0
@top_vec_global = global <2 x ptr addrspace(1)> zeroinitializer #0

declare void @callee(ptr)
declare void @callee0()
declare void @llvm.memset.p0.i64(ptr, i8, i64, i1)
declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)

; 1. Non-leaf ELF COMDAT with verbatim "\01" name keeps its stack-map group.
; CHECK:      .section cjmeta_stackmap,"aG",@progbits,verbatim_comdat,comdat,unique,
; CHECK-NEXT: .Lstack_map.verbatim_comdat:
define linkonce_odr void @"\01verbatim_comdat"() comdat($verbatim_comdat) gc "cangjie" {
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @callee0, i32 0, i32 0, i32 0, i32 0)
  ret void
}

; 2. COMDAT cjinit listed in !pkg_init_func is emitted in cjmeta_globalinitfunc.
define linkonce_odr void @comdat_init() "cjinit" comdat($comdat_init) gc "cangjie" {
  ret void
}

; 3. Whole struct-live on a struct containing <2 x ptr addrspace(1)> visits both lanes.
; CHECK-LABEL: .Lstack_map.alloca_vec_struct:
; CHECK:       #SlotsNums: 1{{$}}
; CHECK-NEXT:  BaseOffset: -8, SlotBits: 0x3[ -8 -16 ]{{$}}
define void @alloca_vec_struct() gc "cangjie" {
  %a = alloca { <2 x ptr addrspace(1)> }, align 16
  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 16, i1 false)
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %a, i32 0, i32 0) ["struct-live"(ptr %a)]
  ret void
}

; 4. Whole struct-live on a static multi-element alloca visits every element.
; CHECK-LABEL: .Lstack_map.alloca_multi_elem:
; CHECK:       #SlotsNums: 1{{$}}
; CHECK-NEXT:  BaseOffset: -8, SlotBits: 0x3[ -8 -16 ]{{$}}
define void @alloca_multi_elem() gc "cangjie" {
  %a = alloca ptr addrspace(1), i32 2, align 8
  call void @llvm.memset.p0.i64(ptr %a, i8 0, i64 16, i1 false)
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %a, i32 0, i32 0) ["struct-live"(ptr %a)]
  ret void
}

; 5. Explicit gc-live alloca without a struct-live pair is still scanned for AS1 roots.
; CHECK-LABEL: .Lstack_map.gclive_alloca_only:
; CHECK:       #SlotsNums: 1{{$}}
; CHECK-NEXT:  BaseOffset: -8, SlotBits: 0x1[ -8 ]{{$}}
define void @gclive_alloca_only() gc "cangjie" {
  %a = alloca ptr addrspace(1), align 8
  store ptr addrspace(1) null, ptr %a, align 8
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %a, i32 0, i32 0) ["gc-live"(ptr %a)]
  ret void
}

; 6. Mixed gc-live FI A and struct-live FI B keep exact alloca indices and scan both.
; CHECK-LABEL: .Lstack_map.mixed_gclive_and_structlive:
; CHECK:       #SlotsNums: 1{{$}}
; CHECK-NEXT:  BaseOffset: -8, SlotBits: 0x5[ -8 -24 ]{{$}}
define void @mixed_gclive_and_structlive() gc "cangjie" {
  %a = alloca ptr addrspace(1), align 8
  %b = alloca { i64, ptr addrspace(1) }, align 8
  store ptr addrspace(1) null, ptr %a, align 8
  call void @llvm.memset.p0.i64(ptr %b, i8 0, i64 16, i1 false)
  %b1 = getelementptr inbounds i8, ptr %b, i64 8
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void (ptr)) @callee, i32 1, i32 0, ptr %b, i32 0, i32 0) ["gc-live"(ptr %a), "struct-live"(ptr %b1)]
  ret void
}

; 7. Spilled non-GC deopt operands must not enter RefPairs (odd or even count).
; CHECK-LABEL: .Lstack_map.spilled_deopt_single:
; CHECK:       #SlotsNums: 0{{$}}
define void @spilled_deopt_single(i64 %x) gc "cangjie" {
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @callee0, i32 0, i32 0, i32 0, i32 0) ["deopt"(i64 %x)]
  ret void
}

; CHECK-LABEL: .Lstack_map.spilled_deopt_pair:
; CHECK:       #SlotsNums: 0{{$}}
define void @spilled_deopt_pair(i64 %x, i64 %y) gc "cangjie" {
  call token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @callee0, i32 0, i32 0, i32 0, i32 0) ["deopt"(i64 %x, i64 %y)]
  ret void
}

; CHECK:      .section cjmeta_globalinitfunc,"awR",@progbits
; CHECK-NEXT: .quad comdat_init

; CHECK:      .section cjmeta_gcroots,"awR",@progbits
; CHECK-NEXT: .quad .LRef.vec_global+16
; CHECK-NEXT: .quad .LRef.vec_global+24
; CHECK-NEXT: .quad .LRef.top_vec_global+0
; CHECK-NEXT: .quad .LRef.top_vec_global+8

attributes #0 = { "CJGlobalValue" }
!pkg_init_func = !{!0}
!0 = !{!"comdat_init"}
