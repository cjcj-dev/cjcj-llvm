; REQUIRES: aarch64
; RUN: rm -rf %t; mkdir %t
; RUN: llc -mtriple=arm64-apple-macos11 -addrsig -filetype=obj %s -o %t/v3.o
; RUN: llc -mtriple=arm64-apple-macos11 -addrsig -cj-legacy-funcmap -filetype=obj %s -o %t/v2.o
; RUN: %lld -arch arm64 -dylib --icf=all %t/v3.o -o %t/v3.all
; RUN: llvm-nm %t/v3.all | FileCheck %s
; RUN: %lld -arch arm64 -dylib --icf=safe %t/v3.o -o %t/v3.safe
; RUN: llvm-nm %t/v3.safe | FileCheck %s
; RUN: %lld -arch arm64 -dylib --icf=safe_thunks %t/v3.o -o %t/v3.thunks
; RUN: llvm-nm %t/v3.thunks | FileCheck %s
; RUN: %lld -arch arm64 -dylib --icf=all %t/v2.o -o %t/v2.all
; RUN: llvm-nm %t/v2.all | FileCheck %s

; All functions have the same body. Each managed function owns a function map
; entry which relates its start address to its method descriptor, so it must
; keep an address of its own. Only the native pair may fold.
; CHECK-DAG: [[#%.16x,NATIVE:]] T _native{{$}}
; CHECK-DAG: [[#%.16x,NATIVE]] T _native2
; CHECK-DAG: [[#%.16x,NATIVE+8]] T _managed{{$}}
; CHECK-DAG: [[#%.16x,NATIVE+16]] T _managed2

define i32 @native() { ret i32 7 }
define i32 @native2() { ret i32 7 }
define i32 @managed() "cj_fast_call" gc "cangjie" { ret i32 7 }
define i32 @managed2() "cj_fast_call" gc "cangjie" { ret i32 7 }

!llvm.module.flags = !{!0}
!0 = !{i32 1, !"Cangjie_PACKAGE_ID", !"test"}
