; RUN: llc -mtriple=x86_64-apple-macosx11 -verify-machineinstrs -cj-verify-frame-symmetry %s -o - | FileCheck %s --check-prefix=WEAK
; RUN: sed 's/linkonce_odr/weak/' %s | llc -mtriple=x86_64-apple-macosx11 -o - | FileCheck %s --check-prefix=WEAK
; RUN: sed 's/linkonce_odr/internal/' %s | llc -mtriple=x86_64-apple-macosx11 -o - | FileCheck %s --check-prefix=LOCAL
; RUN: sed 's/linkonce_odr/external/' %s | llc -mtriple=x86_64-apple-macosx11 -o - | FileCheck %s --check-prefix=STRONG
; RUN: llc -mtriple=x86_64-apple-macosx11 -verify-machineinstrs -cj-verify-frame-symmetry -filetype=obj %s -o %t.a.o
; RUN: sed 's/pkgA/pkgB/' %s | llc -mtriple=x86_64-apple-macosx11 -verify-machineinstrs -cj-verify-frame-symmetry -filetype=obj -o %t.b.o
; RUN: ld64.lld -dylib -arch x86_64 -platform_version macos 11 11 -undefined dynamic_lookup %t.a.o %t.b.o -o %t.dylib
; RUN: llvm-objdump -h %t.dylib | FileCheck %s --check-prefix=LINK
; RUN: llvm-nm -m %t.dylib | FileCheck %s --check-prefix=SYMS

; The map and its descriptor follow the function's linkage across packages.
; WEAK:      .private_extern ___cj_funcmap._shared
; WEAK-NEXT: .weak_definition ___cj_funcmap._shared
; WEAK-NEXT: ___cj_funcmap._shared:
; WEAK-NEXT: .quad Lfunc_begin0
; WEAK-NEXT: .quad ___cj_method_desc._shared
; WEAK:      .private_extern ___cj_method_desc._shared
; WEAK-NEXT: .weak_definition ___cj_method_desc._shared
; WEAK-NEXT: ___cj_method_desc._shared:
; STRONG:      .private_extern ___cj_funcmap._shared
; STRONG-NEXT: ___cj_funcmap._shared:
; STRONG:      .private_extern ___cj_method_desc._shared
; STRONG-NEXT: ___cj_method_desc._shared:
; LOCAL: __CJ_METADATA,__cjfuncmap
; LOCAL-NOT: .private_extern
; LOCAL: {{ltmp[0-9]+}}:
; LOCAL-NEXT: .quad Lfunc_begin0
; LOCAL-NEXT: .quad ___cj_method_desc._shared
; LOCAL-NOT: .private_extern

; One 40-byte method descriptor and one 16-byte pair, without dead stripping.
; LINK: __cjmethodinfo 00000028
; LINK: __cjfuncmap 00000010
; SYMS-DAG: (__CJ_METADATA,__cjfuncmap) non-external (was a private external) ___cj_funcmap._shared
; SYMS-DAG: (__DATA_CONST,__cjmethodinfo) non-external (was a private external) ___cj_method_desc._shared
; SYMS-DAG: (__TEXT,__text) weak external _shared

define linkonce_odr i64 @shared(i64 %x) "frame-pointer"="all" gc "cangjie" {
  ret i64 %x
}

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"pkgA"}
