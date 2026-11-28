;==============================================================================
;  TULIO - Mascota virtual tipo Tamagochi            (version para PIC-AS / XC8)
;  MCU    : PIC18F4550  (oscilador interno 8 MHz -> Fcy = 2 MHz)
;  Display: OLED SSD1306 128x64 por I2C (direccion 0x78 = 0x3C << 1)
;
;  CONEXIONES
;     RB0 (SDA) -> SDA del OLED   (pull-up externo 4.7k)
;     RB1 (SCL) -> SCL del OLED   (pull-up externo 4.7k)
;     RB2 -> Boton COMER   (a GND, pull-up interno activado)
;     RB3 -> Boton BANAR   (a GND, pull-up interno activado)
;     RB4 -> Boton DORMIR  (a GND, pull-up interno activado)
;     RD0 -> Buzzer ACTIVO
;
;  - Niveles 0-8: comida, higiene y energia. Bajan con el tiempo.
;  - Si alguno es < 3: cara triste y doble pitido cada 5 s.
;  - COMER +3 comida | BANAR +3 higiene | DORMIR recupera energia.
;==============================================================================

#include <xc.inc>

        CONFIG  FOSC = INTOSCIO_EC      ; Oscilador interno, RA6 como I/O
        CONFIG  WDT = OFF
        CONFIG  LVP = OFF
        CONFIG  PBADEN = OFF            ; PORTB digital al reset
        CONFIG  MCLRE = ON
        CONFIG  PWRT = ON
        ; (BOR se deja con el valor por defecto: el nombre choca con el bit RCON.BOR)
        CONFIG  DEBUG = OFF
        CONFIG  XINST = OFF

;------------------------------------------------------------------------------
; Constantes
;------------------------------------------------------------------------------
OLED_ADDR   equ     0x78
FOOD_T      equ     20          ; segundos para bajar 1 punto la comida
HYG_T       equ     30          ; segundos para bajar 1 punto la higiene
ENER_T      equ     40          ; segundos para bajar 1 punto la energia
                                ; (valores cortos para probar; sube a 120+
                                ;  para un juego real)
BTN_FEED    equ     2           ; bits de PORTB
BTN_BATH    equ     3
BTN_SLEEP   equ     4

;------------------------------------------------------------------------------
; Variables en Access RAM  (FOOD, HYG y ENER deben quedar consecutivas)
;------------------------------------------------------------------------------
        PSECT   udata_acs
FOOD:       DS  1
HYG:        DS  1
ENER:       DS  1
STATE:      DS  1               ; bit0 = 1 durmiendo
FACE:       DS  1               ; 0 feliz, 1 triste, 2 durmiendo
FLAGS:      DS  1               ; bit0 = pedir redibujo
PREV:       DS  1
PRESSED:    DS  1
TICKS:      DS  1
TFOOD:      DS  1
THYG:       DS  1
TENER:      DS  1
TALERT:     DS  1
SLEEPT:     DS  1
OPAGE:      DS  1
OCOL:       DS  1
CNT:        DS  1
IDX:        DS  1
LEVEL:      DS  1
ICONIDX:    DS  1
SEGB:       DS  1
TMP:        DS  1
TMP2:       DS  1
D1:         DS  1
D2:         DS  1
D3:         DS  1

;------------------------------------------------------------------------------
; Vector de reset
;------------------------------------------------------------------------------
        PSECT   resetVec,class=CODE,reloc=2
resetVec:
        goto    Main

;==============================================================================
; PROGRAMA
;==============================================================================
        PSECT   mainCode,class=CODE,reloc=2

Main:
        call    Init
Loop:
        call    Delay10ms
        call    ReadButtons
        call    HandleButtons
        incf    TICKS,f,a
        movlw   100
        cpfseq  TICKS,a
        bra     Loop
        clrf    TICKS,a
        call    OneSecond           ; cada 1 segundo
        bra     Loop

;==============================================================================
; INICIALIZACION
;==============================================================================
Init:
        movlw   0x72                ; INTOSC 8 MHz
        movwf   OSCCON,a
        movlw   0x0F                ; pines digitales
        movwf   ADCON1,a
        movlw   0x07                ; comparadores apagados
        movwf   CMCON,a

        movlw   0xFF                ; PORTB entradas (botones + I2C)
        movwf   TRISB,a
        bcf     INTCON2,7,a         ; RBPU = 0 -> pull-ups internos PORTB
        clrf    TRISD,a             ; PORTD salidas (buzzer)
        clrf    LATD,a

        movlw   8
        movwf   FOOD,a
        movwf   HYG,a
        movwf   ENER,a
        clrf    STATE,a
        clrf    FLAGS,a
        clrf    TICKS,a
        clrf    SLEEPT,a
        movlw   0x1C
        movwf   PREV,a
        movlw   FOOD_T
        movwf   TFOOD,a
        movlw   HYG_T
        movwf   THYG,a
        movlw   ENER_T
        movwf   TENER,a
        movlw   5
        movwf   TALERT,a

        call    I2C_Init
        movlw   10                  ; 100 ms para que el OLED arranque
        call    DelayN
        call    OLED_Init
        call    ClearScreen
        call    DrawName
        call    Redraw
        call    BeepShort           ; pitido de bienvenida
        return

;==============================================================================
; BOTONES (deteccion de flanco; muestreo cada 10 ms = antirrebote)
;==============================================================================
ReadButtons:
        movf    PORTB,w,a
        andlw   0x1C
        movwf   TMP,a
        comf    TMP,w,a             ; ~actual
        andwf   PREV,w,a            ; estaba suelto y ahora presionado
        andlw   0x1C
        movwf   PRESSED,a
        movff   TMP,PREV
        return

HandleButtons:
        movf    PRESSED,f,a
        bz      hb_end
        btfsc   STATE,0,a           ; si duerme, cualquier boton despierta
        bra     hb_wake
        btfsc   PRESSED,BTN_FEED,a
        bra     hb_feed
        btfsc   PRESSED,BTN_BATH,a
        bra     hb_bath
        btfsc   PRESSED,BTN_SLEEP,a
        bra     hb_sleep
hb_end:
        return

hb_feed:
        lfsr    0,FOOD
        call    AddStat
        bra     hb_done
hb_bath:
        lfsr    0,HYG
        call    AddStat
hb_done:
        call    BeepShort
        bra     Redraw

hb_sleep:
        movlw   1
        movwf   STATE,a
        clrf    SLEEPT,a
        call    BeepShort
        bra     Redraw

hb_wake:
        clrf    STATE,a
        call    BeepShort
        bra     Redraw

; Suma 3 al nivel apuntado por FSR0 (maximo 8)
AddStat:
        movlw   3
        addwf   INDF0,f,a
        movlw   8
        cpfsgt  INDF0,a             ; si INDF0 > 8 ...
        return
        movwf   INDF0,a             ; ... lo limita a 8
        return

; Resta 1 al nivel apuntado por FSR0 (minimo 0)
DecStat:
        tstfsz  INDF0,a
        decf    INDF0,f,a
        bsf     FLAGS,0,a
        return

;==============================================================================
; LOGICA DE 1 SEGUNDO
;==============================================================================
OneSecond:
        btfsc   STATE,0,a
        bra     Sleeping

        decfsz  TFOOD,f,a
        bra     os1
        movlw   FOOD_T
        movwf   TFOOD,a
        lfsr    0,FOOD
        call    DecStat
os1:
        decfsz  THYG,f,a
        bra     os2
        movlw   HYG_T
        movwf   THYG,a
        lfsr    0,HYG
        call    DecStat
os2:
        decfsz  TENER,f,a
        bra     os3
        movlw   ENER_T
        movwf   TENER,a
        lfsr    0,ENER
        call    DecStat
os3:
        call    CheckAlert
        btfss   FLAGS,0,a
        return
        bcf     FLAGS,0,a
        bra     Redraw

Sleeping:
        movlw   1
        xorwf   SLEEPT,f,a
        btfsc   SLEEPT,0,a          ; solo cada 2 segundos
        return
        incf    ENER,f,a
        movlw   8
        cpfslt  ENER,a              ; ENER < 8 ?
        bra     sl_wake
        bra     Redraw
sl_wake:
        clrf    STATE,a             ; descansado: se despierta solo
        call    BeepShort
        bra     Redraw

; Aviso sonoro cada 5 s si algun nivel es menor a 3
CheckAlert:
        decfsz  TALERT,f,a
        return
        movlw   5
        movwf   TALERT,a
        movlw   3
        cpfslt  FOOD,a
        bra     ca2
        bra     BeepAlarm
ca2:
        cpfslt  HYG,a
        bra     ca3
        bra     BeepAlarm
ca3:
        cpfslt  ENER,a
        return
        bra     BeepAlarm

;==============================================================================
; BUZZER (activo, RD0)
;==============================================================================
BeepShort:                          ; ~100 ms
        bsf     LATD,0,a
        movlw   10
        call    DelayN
        bcf     LATD,0,a
        return

BeepAlarm:                          ; doble pitido
        call    BeepShort
        movlw   10
        call    DelayN
        bra     BeepShort

;==============================================================================
; RETARDOS
;==============================================================================
Delay10ms:                          ; ~10 ms @ Fcy = 2 MHz
        movlw   27
        movwf   D2,a
dl_o:
        movlw   250
        movwf   D1,a
dl_i:
        decfsz  D1,f,a
        bra     dl_i
        decfsz  D2,f,a
        bra     dl_o
        return

DelayN:                             ; W x 10 ms
        movwf   D3,a
dn_l:
        call    Delay10ms
        decfsz  D3,f,a
        bra     dn_l
        return

;==============================================================================
; I2C MAESTRO (MSSP) - 100 kHz
;   Bits de SSPCON2: SEN=0, RSEN=1, PEN=2, RCEN=3, ACKEN=4
;==============================================================================
I2C_Init:
        movlw   0x28                ; SSPEN=1, modo maestro I2C
        movwf   SSPCON1,a
        clrf    SSPCON2,a
        movlw   19                  ; Fosc/(4*(19+1)) = 100 kHz
        movwf   SSPADD,a
        movlw   0x80                ; slew rate desactivado (100 kHz)
        movwf   SSPSTAT,a
        return

I2C_Idle:                           ; espera bus libre
        movf    SSPCON2,w,a
        andlw   0x1F
        bnz     I2C_Idle
        btfsc   SSPSTAT,2,a         ; R/W = transmision en curso
        bra     I2C_Idle
        return

I2C_Start:
        call    I2C_Idle
        bsf     SSPCON2,0,a         ; SEN
        bra     I2C_Idle

I2C_Stop:
        call    I2C_Idle
        bsf     SSPCON2,2,a         ; PEN
        bra     I2C_Idle

I2C_Write:                          ; envia W
        movwf   TMP2,a
        call    I2C_Idle
        movf    TMP2,w,a
        movwf   SSPBUF,a
        bra     I2C_Idle

;==============================================================================
; OLED SSD1306
;==============================================================================
OLED_Cmd:                           ; envia el comando en W
        movwf   TMP,a
        call    I2C_Start
        movlw   OLED_ADDR
        call    I2C_Write
        movlw   0x00                ; control: comando
        call    I2C_Write
        movf    TMP,w,a
        call    I2C_Write
        bra     I2C_Stop

OLED_DataBegin:                     ; inicia flujo de datos (cerrar con I2C_Stop)
        call    I2C_Start
        movlw   OLED_ADDR
        call    I2C_Write
        movlw   0x40                ; control: datos
        bra     I2C_Write

OLED_SetPos:                        ; posiciona en OPAGE (0-7) y OCOL (0-127)
        movf    OPAGE,w,a
        iorlw   0xB0
        call    OLED_Cmd
        movf    OCOL,w,a
        andlw   0x0F
        call    OLED_Cmd
        swapf   OCOL,w,a
        andlw   0x0F
        iorlw   0x10
        bra     OLED_Cmd

OLED_Init:
        call    I2C_Start
        movlw   OLED_ADDR
        call    I2C_Write
        movlw   0x00                ; flujo de comandos
        call    I2C_Write
        movlw   low(InitTab)
        movwf   TBLPTRL,a
        movlw   high(InitTab)
        movwf   TBLPTRH,a
        movlw   low highword(InitTab)
        movwf   TBLPTRU,a
        movlw   25
        movwf   CNT,a
        call    SendTable
        bra     I2C_Stop

SendTable:                          ; envia CNT bytes de la tabla apuntada por TBLPTR
st_l:
        tblrd*+
        movf    TABLAT,w,a
        call    I2C_Write
        decfsz  CNT,f,a
        bra     st_l
        return

ClearScreen:
        clrf    OPAGE,a
cs_p:
        clrf    OCOL,a
        call    OLED_SetPos
        call    OLED_DataBegin
        movlw   128
        movwf   CNT,a
cs_b:
        movlw   0
        call    I2C_Write
        decfsz  CNT,f,a
        bra     cs_b
        call    I2C_Stop
        incf    OPAGE,f,a
        movlw   8
        cpfseq  OPAGE,a
        bra     cs_p
        return

;==============================================================================
; DIBUJO
;==============================================================================
DrawName:                           ; "TULIO" en la pagina 0
        clrf    OPAGE,a
        movlw   49
        movwf   OCOL,a
        call    OLED_SetPos
        call    OLED_DataBegin
        movlw   low(NameTab)
        movwf   TBLPTRL,a
        movlw   high(NameTab)
        movwf   TBLPTRH,a
        movlw   low highword(NameTab)
        movwf   TBLPTRU,a
        movlw   30
        movwf   CNT,a
        call    SendTable
        bra     I2C_Stop

Redraw:
        ; --- decide la cara ---
        btfsc   STATE,0,a
        bra     rd_sleep
        movlw   3
        cpfslt  FOOD,a
        bra     rd2
        bra     rd_sad
rd2:
        cpfslt  HYG,a
        bra     rd3
        bra     rd_sad
rd3:
        cpfslt  ENER,a
        bra     rd_happy
rd_sad:
        movlw   1
        bra     rd_set
rd_happy:
        movlw   0
        bra     rd_set
rd_sleep:
        movlw   2
rd_set:
        movwf   FACE,a
        call    DrawFace

        ; --- barras de estado ---
        movlw   4
        movwf   OPAGE,a
        clrf    ICONIDX,a
        movff   FOOD,LEVEL
        call    DrawBar
        movlw   5
        movwf   OPAGE,a
        movlw   1
        movwf   ICONIDX,a
        movff   HYG,LEVEL
        call    DrawBar
        movlw   6
        movwf   OPAGE,a
        movlw   2
        movwf   ICONIDX,a
        movff   ENER,LEVEL
        bra     DrawBar

DrawFace:                           ; sprite 16x16 en paginas 2 y 3, columna 56
        movf    FACE,w,a
        mullw   32
        movlw   low(FaceTab)
        addwf   PRODL,w,a
        movwf   TBLPTRL,a
        movlw   high(FaceTab)
        addwfc  PRODH,w,a
        movwf   TBLPTRH,a
        movlw   low highword(FaceTab)
        movwf   TBLPTRU,a
        movlw   2
        movwf   OPAGE,a
        movlw   56
        movwf   OCOL,a
        call    OLED_SetPos
        call    OLED_DataBegin
        movlw   16
        movwf   CNT,a
        call    SendTable
        call    I2C_Stop
        incf    OPAGE,f,a
        call    OLED_SetPos
        call    OLED_DataBegin
        movlw   16
        movwf   CNT,a
        call    SendTable
        bra     I2C_Stop

DrawBar:                            ; usa OPAGE, ICONIDX, LEVEL
        movlw   34
        movwf   OCOL,a
        call    OLED_SetPos
        call    OLED_DataBegin

        movf    ICONIDX,w,a         ; icono 8x8
        mullw   8
        movlw   low(IconTab)
        addwf   PRODL,w,a
        movwf   TBLPTRL,a
        movlw   high(IconTab)
        addwfc  PRODH,w,a
        movwf   TBLPTRH,a
        movlw   low highword(IconTab)
        movwf   TBLPTRU,a
        movlw   8
        movwf   CNT,a
        call    SendTable

        movlw   4                   ; separacion
        movwf   CNT,a
bar_g:
        movlw   0
        call    I2C_Write
        decfsz  CNT,f,a
        bra     bar_g

        clrf    IDX,a               ; 8 segmentos
bar_s:
        movlw   0x42                ; vacio
        movwf   SEGB,a
        movf    LEVEL,w,a
        cpfslt  IDX,a               ; IDX < LEVEL ?
        bra     bar_5
        movlw   0x7E                ; lleno
        movwf   SEGB,a
bar_5:
        movlw   5
        movwf   CNT,a
bar_p:
        movf    SEGB,w,a
        call    I2C_Write
        decfsz  CNT,f,a
        bra     bar_p
        movlw   0
        call    I2C_Write
        incf    IDX,f,a
        movlw   8
        cpfseq  IDX,a
        bra     bar_s
        bra     I2C_Stop

;==============================================================================
; TABLAS (memoria de programa)
;==============================================================================
; Comandos de inicializacion SSD1306 (25 bytes + 1 de relleno)
InitTab:
        db      0xAE, 0xD5, 0x80, 0xA8, 0x3F, 0xD3, 0x00, 0x40
        db      0x8D, 0x14, 0x20, 0x02, 0xA1, 0xC8, 0xDA, 0x12
        db      0x81, 0xCF, 0xD9, 0xF1, 0xDB, 0x40, 0xA4, 0xA6
        db      0xAF, 0x00

; "TULIO" fuente 5x7 + 1 columna de espacio por letra (30 bytes)
NameTab:
        db      0x01, 0x01, 0x7F, 0x01, 0x01, 0x00      ; T
        db      0x3F, 0x40, 0x40, 0x40, 0x3F, 0x00      ; U
        db      0x7F, 0x40, 0x40, 0x40, 0x40, 0x00      ; L
        db      0x00, 0x41, 0x7F, 0x41, 0x00, 0x00      ; I
        db      0x3E, 0x41, 0x41, 0x41, 0x3E, 0x00      ; O

; Iconos 8x8: comida, higiene (burbuja), energia (luna)
IconTab:
        db      0x1C, 0x3E, 0x7F, 0x7F, 0x7F, 0x3E, 0x1C, 0x08
        db      0x3C, 0x42, 0x81, 0x81, 0x81, 0x81, 0x42, 0x3C
        db      0x3C, 0x7E, 0xE7, 0xC3, 0x81, 0x00, 0x00, 0x00

; Caras 16x16 (16 bytes pagina superior + 16 bytes pagina inferior)
FaceTab:
        ; 0 = FELIZ
        db      0xC0, 0x30, 0x08, 0x04, 0x64, 0x62, 0x01, 0x01
        db      0x01, 0x01, 0x62, 0x64, 0x04, 0x08, 0x30, 0xC0
        db      0x03, 0x0C, 0x10, 0x20, 0x22, 0x44, 0x88, 0x88
        db      0x88, 0x88, 0x44, 0x22, 0x20, 0x10, 0x0C, 0x03
        ; 1 = TRISTE
        db      0xC0, 0x30, 0x08, 0x04, 0x64, 0x62, 0x01, 0x01
        db      0x01, 0x01, 0x62, 0x64, 0x04, 0x08, 0x30, 0xC0
        db      0x03, 0x0C, 0x10, 0x20, 0x28, 0x44, 0x82, 0x82
        db      0x82, 0x82, 0x44, 0x28, 0x20, 0x10, 0x0C, 0x03
        ; 2 = DURMIENDO (ojos cerrados)
        db      0xC0, 0x30, 0x08, 0x04, 0x44, 0x42, 0x01, 0x01
        db      0x01, 0x01, 0x42, 0x44, 0x04, 0x08, 0x30, 0xC0
        db      0x03, 0x0C, 0x10, 0x20, 0x20, 0x40, 0x88, 0x88
        db      0x88, 0x88, 0x40, 0x20, 0x20, 0x10, 0x0C, 0x03

        END     resetVec