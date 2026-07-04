PROCESSOR 12F629
#include <xc.inc>
    ; GP0-1 = input
    ; GP2   = output
    ; GP3   = MCLR/input
    ; GP4-5 = Timer1 chrystal pins
    
;============================================================
; ---- Pinout ----
; GP0 - Input  - Manual pulse interrupt
; GP1 - Output - LED push-pull Red/Green
; GP2 - Output - Mosfet gate drive pin
; GP3 - Input  - MCLR
; GP4 - Input  - Chrystal pin
; GP5 - Input  - Chrystal pin

;============================================================
; Configuration
;============================================================
CONFIG  FOSC = INTRCIO	; Set internal Timer
CONFIG  WDTE = OFF	; Turn on watchdog timer for production
CONFIG  PWRTE = ON	; Power on delay
CONFIG  MCLRE = OFF	; External Reset pin
CONFIG  BOREN = ON	; Brownout reset 
CONFIG  CP = OFF	; Don't lock program code
CONFIG  CPD = OFF	; Don't lock EEPROM 
 
;============================================================
; Constants
;============================================================
PULSE_MODE  EQU     0
PULSE5S	    EQU	    10

; 24h = 86400s, 172800 half-seconds = 02A300H .5s/day
#define DAYHALFSECS (24 * 60 * 60 * 2)
#define DAYHI	    (((DAYHALFSECS) >> 16) and 0xFF)
#define DAYMID	    (((DAYHALFSECS) >>  8) and 0xFF)
#define DAYLO	    ((DAYHALFSECS)	   and 0xFF)	    	    
	        
#define	T1HRZ		32768
#define T1NUM		1	
#define T1DEN		2
#define T1COUNTS    ((T1HRZ * T1NUM) / T1DEN)
#define T1PRELOAD   (65536 - T1COUNTS)
#define T1PREHI	    (((T1PRELOAD) >> 8) and 0xFF)
#define T1PRELO	    ((T1PRELOAD)	and 0xFF)    
	    
;============================================================
; Preprocessor macros
;============================================================
	    
; Preload Timer1	    
PRELOADT1 MACRO
    banksel TMR1H
    movlw   T1PREHI
    movwf   TMR1H
    movlw   T1PRELO
    movwf   TMR1L
ENDM

; Incriment a 3-byte 24hr counter
INC24 MACRO hi,md,lo
    banksel lo
    incf    lo, f
    btfss   ZERO
    goto    $+4
 
    incf    md, f
    btfss   ZERO
    goto    $+2
 
    incf    hi, f
ENDM
 
; Clear the 3-byte 24hr timer  
CLEAR24 MACRO hi,md,lo
    banksel lo
    clrf    lo
    clrf    md
    clrf    hi
ENDM
 
; Compare two 3-byte 24hr time values
; Goto failLabel if not equal
CMP24_EQU MACRO hi1,md1,lo1,hi2,md2,lo2,failLabel
    banksel hi1
    movf    hi1, w
    xorlw   hi2
    btfss   ZERO
    goto    failLabel
 
    movf    md1, w
    xorlw   md2
    btfss   ZERO
    goto    failLabel
 
    movf    lo1, w
    xorlw   lo2
    btfss   ZERO
    goto    failLabel
ENDM
 
 GLOBAL	tick_hi
 GLOBAL tick_mid
 GLOBAL tick_lo
 
;============================================================
; RAM
;============================================================
PSECT udata_shr 
tick_lo:
    DS 1
tick_mid:
    DS 1
tick_hi:
    DS 1
pulseTicks:
    DS 1
flags:
    DS 1
startDelay:
    DS 1
statusTmp:
    DS 1
wTmp:
    DS 1
    
;============================================================
; Reset vector
;============================================================
PSECT resetVec,abs,class=CODE,delta=2
resetVec:
    pagesel main
    goto    main
    
    
PSECT intVec,class=CODE, delta=2
intVec:
    goto isr
    
;============================================================
; Main code
;============================================================    
PSECT code

main:
    ; Disable comparator
    banksel CMCON
    movlw   00000111B
    movwf    CMCON
    
    ; Setup GPIO
    ; GP0   = input
    ; GP1   = Output 
    ; GP2   = output
    ; GP3   = MCLR/input
    ; GP4-5 = Timer1 chrystal pins
    banksel TRISIO
    movlw   00111001B
    movwf   TRISIO
    
    ; Enable weak pull-up on GP0
    banksel WPU
    bsf	    WPU0
    banksel OPTION_REG
    bcf	    nGPPU ; Enable global pullups 
    
    ; Turn on power led
    banksel GPIO
    bcf	    GP1
    
    ; Setup interrupt on change
    banksel INTCON
    bsf	    GIE	    ; Enable global interrupts 
    bsf	    GPIE    ; Enable port interrupts
    movf    GPIO, w ; Read initial values
    bcf	    GPIF    ; Clear the port interrupt flag

clear:
    ; Clear all the io pins
    banksel GPIO
    clrf    GPIO
    
    CLEAR24 tick_hi,tick_mid,tick_lo
    clrf    pulseTicks
    clrf    flags
    
    
    ; Clear timer interrupt
    banksel PIR1
    bcf	    TMR1IF 
   
    banksel T1CON
    clrf    T1CON
    bsf	    T1OSCEN
    
    ; Cristal Startup delay
    banksel startDelay
    movlw   0FFH
    movwf   startDelay
    
oscWait:
    decfsz  startDelay, f
    goto    oscWait
    
//    PRELOADT1
    
    banksel T1CON
    bsf	    nT1SYNC
    bsf	    TMR1CS
    bsf	    TMR1ON
    
    banksel PIE1
    bsf	    TMR1IE
    
    banksel INTCON
    bsf	    PEIE
    bsf	    GIE
    
mainLoop:
    sleep
    nop
    goto    mainLoop
    
;============================================================
; Interrupt Vector
;============================================================    
isr:
    ; Save context 
    banksel wTmp
    movwf   wTmp
    swapf   STATUS, w
    movwf   statusTmp
    
    banksel PIR1
    btfss   TMR1IF
    goto    isrExit
    ; Timer1 has an interrupt
    
    bcf	    TMR1IF
    banksel T1CON
    bcf	    TMR1ON ; Turn off and reset Timer1
    PRELOADT1
    banksel T1CON
    bsf	    TMR1ON
    
    ; Check if pulse mode is active right now
    banksel flags
    btfsc   flags, PULSE_MODE
    goto    pulseService
    
    ; Check if the override button is pressed
    banksel INTCON
    btfsc   GPIF
    goto    pulseInit
    
    INC24 tick_hi, tick_mid, tick_lo
    CMP24_EQU tick_hi, tick_mid, tick_lo, DAYHI, DAYMID, DAYLO, isrExit
    
; Setup pulse
pulseInit:
    banksel GPIO
    bsf	    GP2 ; Turn on mosfet gate pin
    bsf	    GP1 ; Turn on LED indicator pin
    movf    GPIO, w ; read GPIO to clear mismatch
    
    banksel INTCON
    bcf	    GPIF
    
    banksel pulseTicks
    movlw   PULSE5S
    movwf   pulseTicks
    bsf	    flags, PULSE_MODE
    goto    isrExit
    
pulseService:
    banksel pulseTicks
    decfsz  pulseTicks, f
    goto    isrExit
    ; pulse finished
    
    banksel GPIO
    bcf	    GP2 ; Clear gate pin
    bcf	    GP1	; Change LED indicator
    
    CLEAR24 tick_hi, tick_mid, tick_lo
    bcf	    flags, PULSE_MODE
    
isrExit:
    banksel statusTmp
    swapf   statusTmp, w
    movwf   STATUS
    swapf   wTmp, f
    swapf   wTmp, w
    retfie
    
END	resetVec