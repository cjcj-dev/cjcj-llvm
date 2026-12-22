; RUN: llc -mtriple=aarch64-linux-gnu -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,ELF
; RUN: llc -mtriple=arm64-apple-darwin -verify-machineinstrs < %s | FileCheck %s --check-prefixes=CHECK,MACHO --implicit-check-not=x27

; x28 holds ThreadLocalData. Mach-O also gives up x27, its compact unwind pair.
; Thirty-two live values need every register that is left. The return poll after
; cj_return_pc reads x28.
; CHECK-LABEL: {{^_?}}managed:
; CHECK-NOT:     {{[xw]}}28
; ELF:           x27
; CHECK-NOT:     {{[xw]}}28
; CHECK:       cj_return_pc0:

; CHECK-LABEL: {{^_?}}wrapper:
; CHECK-NOT:     {{[xw]}}28
; ELF:           x27
; CHECK-NOT:     {{[xw]}}28
; CHECK:         ret

; CHECK-LABEL: {{^_?}}plain:
; CHECK:         stp x28, x27, [sp
; MACHO:         ldr x27, [x0]
; MACHO:         str x27, [x0]
; CHECK:         ldp x28, x27, [sp
; CHECK:         ret

define void @managed(ptr %p) gc "cangjie" {
  %v0 = load volatile i64, ptr %p
  %v1 = load volatile i64, ptr %p
  %v2 = load volatile i64, ptr %p
  %v3 = load volatile i64, ptr %p
  %v4 = load volatile i64, ptr %p
  %v5 = load volatile i64, ptr %p
  %v6 = load volatile i64, ptr %p
  %v7 = load volatile i64, ptr %p
  %v8 = load volatile i64, ptr %p
  %v9 = load volatile i64, ptr %p
  %v10 = load volatile i64, ptr %p
  %v11 = load volatile i64, ptr %p
  %v12 = load volatile i64, ptr %p
  %v13 = load volatile i64, ptr %p
  %v14 = load volatile i64, ptr %p
  %v15 = load volatile i64, ptr %p
  %v16 = load volatile i64, ptr %p
  %v17 = load volatile i64, ptr %p
  %v18 = load volatile i64, ptr %p
  %v19 = load volatile i64, ptr %p
  %v20 = load volatile i64, ptr %p
  %v21 = load volatile i64, ptr %p
  %v22 = load volatile i64, ptr %p
  %v23 = load volatile i64, ptr %p
  %v24 = load volatile i64, ptr %p
  %v25 = load volatile i64, ptr %p
  %v26 = load volatile i64, ptr %p
  %v27 = load volatile i64, ptr %p
  %v28 = load volatile i64, ptr %p
  %v29 = load volatile i64, ptr %p
  %v30 = load volatile i64, ptr %p
  %v31 = load volatile i64, ptr %p
  store volatile i64 %v0, ptr %p
  store volatile i64 %v1, ptr %p
  store volatile i64 %v2, ptr %p
  store volatile i64 %v3, ptr %p
  store volatile i64 %v4, ptr %p
  store volatile i64 %v5, ptr %p
  store volatile i64 %v6, ptr %p
  store volatile i64 %v7, ptr %p
  store volatile i64 %v8, ptr %p
  store volatile i64 %v9, ptr %p
  store volatile i64 %v10, ptr %p
  store volatile i64 %v11, ptr %p
  store volatile i64 %v12, ptr %p
  store volatile i64 %v13, ptr %p
  store volatile i64 %v14, ptr %p
  store volatile i64 %v15, ptr %p
  store volatile i64 %v16, ptr %p
  store volatile i64 %v17, ptr %p
  store volatile i64 %v18, ptr %p
  store volatile i64 %v19, ptr %p
  store volatile i64 %v20, ptr %p
  store volatile i64 %v21, ptr %p
  store volatile i64 %v22, ptr %p
  store volatile i64 %v23, ptr %p
  store volatile i64 %v24, ptr %p
  store volatile i64 %v25, ptr %p
  store volatile i64 %v26, ptr %p
  store volatile i64 %v27, ptr %p
  store volatile i64 %v28, ptr %p
  store volatile i64 %v29, ptr %p
  store volatile i64 %v30, ptr %p
  store volatile i64 %v31, ptr %p
  ret void
}

define void @wrapper(ptr %p) "pkg_c_wrapper" {
  %v0 = load volatile i64, ptr %p
  %v1 = load volatile i64, ptr %p
  %v2 = load volatile i64, ptr %p
  %v3 = load volatile i64, ptr %p
  %v4 = load volatile i64, ptr %p
  %v5 = load volatile i64, ptr %p
  %v6 = load volatile i64, ptr %p
  %v7 = load volatile i64, ptr %p
  %v8 = load volatile i64, ptr %p
  %v9 = load volatile i64, ptr %p
  %v10 = load volatile i64, ptr %p
  %v11 = load volatile i64, ptr %p
  %v12 = load volatile i64, ptr %p
  %v13 = load volatile i64, ptr %p
  %v14 = load volatile i64, ptr %p
  %v15 = load volatile i64, ptr %p
  %v16 = load volatile i64, ptr %p
  %v17 = load volatile i64, ptr %p
  %v18 = load volatile i64, ptr %p
  %v19 = load volatile i64, ptr %p
  %v20 = load volatile i64, ptr %p
  %v21 = load volatile i64, ptr %p
  %v22 = load volatile i64, ptr %p
  %v23 = load volatile i64, ptr %p
  %v24 = load volatile i64, ptr %p
  %v25 = load volatile i64, ptr %p
  %v26 = load volatile i64, ptr %p
  %v27 = load volatile i64, ptr %p
  %v28 = load volatile i64, ptr %p
  %v29 = load volatile i64, ptr %p
  %v30 = load volatile i64, ptr %p
  %v31 = load volatile i64, ptr %p
  store volatile i64 %v0, ptr %p
  store volatile i64 %v1, ptr %p
  store volatile i64 %v2, ptr %p
  store volatile i64 %v3, ptr %p
  store volatile i64 %v4, ptr %p
  store volatile i64 %v5, ptr %p
  store volatile i64 %v6, ptr %p
  store volatile i64 %v7, ptr %p
  store volatile i64 %v8, ptr %p
  store volatile i64 %v9, ptr %p
  store volatile i64 %v10, ptr %p
  store volatile i64 %v11, ptr %p
  store volatile i64 %v12, ptr %p
  store volatile i64 %v13, ptr %p
  store volatile i64 %v14, ptr %p
  store volatile i64 %v15, ptr %p
  store volatile i64 %v16, ptr %p
  store volatile i64 %v17, ptr %p
  store volatile i64 %v18, ptr %p
  store volatile i64 %v19, ptr %p
  store volatile i64 %v20, ptr %p
  store volatile i64 %v21, ptr %p
  store volatile i64 %v22, ptr %p
  store volatile i64 %v23, ptr %p
  store volatile i64 %v24, ptr %p
  store volatile i64 %v25, ptr %p
  store volatile i64 %v26, ptr %p
  store volatile i64 %v27, ptr %p
  store volatile i64 %v28, ptr %p
  store volatile i64 %v29, ptr %p
  store volatile i64 %v30, ptr %p
  store volatile i64 %v31, ptr %p
  ret void
}

define void @plain(ptr %p) {
  %v0 = load volatile i64, ptr %p
  %v1 = load volatile i64, ptr %p
  %v2 = load volatile i64, ptr %p
  %v3 = load volatile i64, ptr %p
  %v4 = load volatile i64, ptr %p
  %v5 = load volatile i64, ptr %p
  %v6 = load volatile i64, ptr %p
  %v7 = load volatile i64, ptr %p
  %v8 = load volatile i64, ptr %p
  %v9 = load volatile i64, ptr %p
  %v10 = load volatile i64, ptr %p
  %v11 = load volatile i64, ptr %p
  %v12 = load volatile i64, ptr %p
  %v13 = load volatile i64, ptr %p
  %v14 = load volatile i64, ptr %p
  %v15 = load volatile i64, ptr %p
  %v16 = load volatile i64, ptr %p
  %v17 = load volatile i64, ptr %p
  %v18 = load volatile i64, ptr %p
  %v19 = load volatile i64, ptr %p
  %v20 = load volatile i64, ptr %p
  %v21 = load volatile i64, ptr %p
  %v22 = load volatile i64, ptr %p
  %v23 = load volatile i64, ptr %p
  %v24 = load volatile i64, ptr %p
  %v25 = load volatile i64, ptr %p
  %v26 = load volatile i64, ptr %p
  %v27 = load volatile i64, ptr %p
  %v28 = load volatile i64, ptr %p
  %v29 = load volatile i64, ptr %p
  %v30 = load volatile i64, ptr %p
  %v31 = load volatile i64, ptr %p
  store volatile i64 %v0, ptr %p
  store volatile i64 %v1, ptr %p
  store volatile i64 %v2, ptr %p
  store volatile i64 %v3, ptr %p
  store volatile i64 %v4, ptr %p
  store volatile i64 %v5, ptr %p
  store volatile i64 %v6, ptr %p
  store volatile i64 %v7, ptr %p
  store volatile i64 %v8, ptr %p
  store volatile i64 %v9, ptr %p
  store volatile i64 %v10, ptr %p
  store volatile i64 %v11, ptr %p
  store volatile i64 %v12, ptr %p
  store volatile i64 %v13, ptr %p
  store volatile i64 %v14, ptr %p
  store volatile i64 %v15, ptr %p
  store volatile i64 %v16, ptr %p
  store volatile i64 %v17, ptr %p
  store volatile i64 %v18, ptr %p
  store volatile i64 %v19, ptr %p
  store volatile i64 %v20, ptr %p
  store volatile i64 %v21, ptr %p
  store volatile i64 %v22, ptr %p
  store volatile i64 %v23, ptr %p
  store volatile i64 %v24, ptr %p
  store volatile i64 %v25, ptr %p
  store volatile i64 %v26, ptr %p
  store volatile i64 %v27, ptr %p
  store volatile i64 %v28, ptr %p
  store volatile i64 %v29, ptr %p
  store volatile i64 %v30, ptr %p
  store volatile i64 %v31, ptr %p
  ret void
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"test"}
