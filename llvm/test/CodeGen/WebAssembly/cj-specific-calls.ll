; RUN: llc -mtriple=wasm32-unknown-wasi -O2 -verify-machineinstrs < %s | FileCheck %s
; RUN: llc -mtriple=wasm32-unknown-wasi -O2 -filetype=obj < %s -o %t.o
; RUN: llvm-objdump -d -r %t.o | FileCheck %s --check-prefix=OBJ

; X86 and AArch64 expand calls to some Cangjie runtime entry points into custom
; sequences in the AsmPrinter. WebAssembly has no such expansion, so the calls
; must be emitted as ordinary calls rather than being dropped, which would also
; leave their arguments stranded on the operand stack.

target triple = "wasm32-unknown-wasi"

declare void @CJ_MCC_ThrowException(ptr)
declare ptr @CJ_MCC_NewObject(ptr, i32)
declare void @CJ_MRT_PreInitializePackage()

define void @throw(ptr %e) gc "cangjie" {
; CHECK-LABEL: throw:
; CHECK:         local.get 0
; CHECK-NEXT:    call CJ_MCC_ThrowException
; CHECK-NEXT:    # fallthrough-return
; CHECK-NEXT:    end_function
;
; OBJ-LABEL: <throw>:
; OBJ:         local.get 0
; OBJ-NEXT:    call
; OBJ-NEXT:    R_WASM_FUNCTION_INDEX_LEB CJ_MCC_ThrowException
; OBJ-NEXT:    end
  call void @CJ_MCC_ThrowException(ptr %e)
  ret void
}

define ptr @new_object(ptr %ti) gc "cangjie" {
; CHECK-LABEL: new_object:
; CHECK:         local.get 0
; CHECK-NEXT:    i32.const 16
; CHECK-NEXT:    call CJ_MCC_NewObject
; CHECK-NEXT:    # fallthrough-return
; CHECK-NEXT:    end_function
;
; OBJ-LABEL: <new_object>:
; OBJ:         local.get 0
; OBJ-NEXT:    i32.const 16
; OBJ-NEXT:    call
; OBJ-NEXT:    R_WASM_FUNCTION_INDEX_LEB CJ_MCC_NewObject
; OBJ-NEXT:    end
  %obj = call ptr @CJ_MCC_NewObject(ptr %ti, i32 16)
  ret ptr %obj
}

define void @preinitialize() gc "cangjie" {
; CHECK-LABEL: preinitialize:
; CHECK:         call CJ_MRT_PreInitializePackage
; CHECK-NEXT:    # fallthrough-return
; CHECK-NEXT:    end_function
;
; OBJ-LABEL: <preinitialize>:
; OBJ:         call
; OBJ-NEXT:    R_WASM_FUNCTION_INDEX_LEB CJ_MRT_PreInitializePackage
; OBJ-NEXT:    end
  call void @CJ_MRT_PreInitializePackage()
  ret void
}
