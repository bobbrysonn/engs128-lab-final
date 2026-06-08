/************************************************************************/
/*  Processor-controlled real-time audio effects demo                    */
/*  ENGS 128 Final Project                                               */
/************************************************************************/

#include <stdio.h>
#include <stdlib.h>
#include "xil_printf.h"
#include "intc/intc.h"
#include "iic/iic.h"
#include "audio/audio.h"
#include "xuartps.h"

#include "xparameters.h"
#include "xil_exception.h"
#include "xdebug.h"
#include "xiic.h"
#include "xtime_l.h"
#include "xscugic.h"
#include "sleep.h"
#include "xil_cache.h"

#define UART_DEVICE_ID XPAR_PS7_UART_1_DEVICE_ID
#define UART_BASEADDR  XPAR_PS7_UART_1_BASEADDR

#if defined(XPAR_AXI_DDS_0_S00_AXI_BASEADDR)
#define DDS_BASEADDR XPAR_AXI_DDS_0_S00_AXI_BASEADDR
#elif defined(XPAR_AXI_DDS_0_BASEADDR)
#define DDS_BASEADDR XPAR_AXI_DDS_0_BASEADDR
#elif defined(XPAR_ENGS128_AXI_DDS_0_BASEADDR)
#define DDS_BASEADDR XPAR_ENGS128_AXI_DDS_0_BASEADDR
#else
#define DDS_BASEADDR 0x43C00000U
#endif

#if defined(XPAR_EFFECT_CONTROL_AXI_0_S00_AXI_BASEADDR)
#define EFFECT_BASEADDR XPAR_EFFECT_CONTROL_AXI_0_S00_AXI_BASEADDR
#elif defined(XPAR_EFFECT_CONTROL_AXI_0_BASEADDR)
#define EFFECT_BASEADDR XPAR_EFFECT_CONTROL_AXI_0_BASEADDR
#else
#define EFFECT_BASEADDR 0x43C10000U
#endif

#define EFFECT_REG_CONTROL       0
#define EFFECT_REG_GAIN_Q2_14    1
#define EFFECT_REG_CLIP          2
#define EFFECT_REG_DELAY         3
#define EFFECT_REG_MIX_FEEDBACK  4

#define CONTROL_FIR_ENABLE_MASK       0x00000001U
#define CONTROL_FIR_SELECT_SHIFT      1
#define CONTROL_EFFECT_SELECT_SHIFT   3
#define CONTROL_GLOBAL_ENABLE_MASK    0x00000100U

#define EFFECT_PASSTHROUGH 0U
#define EFFECT_DISTORTION  1U
#define EFFECT_ECHO        2U
#define EFFECT_TREMOLO     3U
#define MAX_DELAY_SAMPLES   16383

static volatile u32 *dds_regs = (volatile u32 *)DDS_BASEADDR;
static volatile u32 *effect_regs = (volatile u32 *)EFFECT_BASEADDR;

static XUartPs UartPs;
static XUartPs_Config *Config;
static XIic sIic;
static XScuGic sIntc;

static u32 control_shadow = 0;

const ivt_t ivt[] = {
    {XPAR_FABRIC_AXI_IIC_0_IIC2INTC_IRPT_INTR, (Xil_ExceptionHandler)XIic_InterruptHandler, &sIic}
};

static void flush_uart(void)
{
    while (XUartPs_IsReceiveData(UART_BASEADDR)) {
        XUartPs_ReadReg(UART_BASEADDR, XUARTPS_FIFO_OFFSET);
    }
}

static int read_line(char *buffer, int max_len)
{
    int i = 0;
    char c = 0;

    while (1) {
        while (!XUartPs_IsReceiveData(UART_BASEADDR)) {
        }

        c = (char)XUartPs_ReadReg(UART_BASEADDR, XUARTPS_FIFO_OFFSET);

        if (c == '\r' || c == '\n') {
            buffer[i] = '\0';
            xil_printf("\n\r");
            return i;
        }

        if ((c == 8 || c == 127) && i > 0) {
            i--;
            xil_printf("\b \b");
            continue;
        }

        if (i < max_len - 1) {
            buffer[i++] = c;
            xil_printf("%c", c);
        }
    }
}

static int read_int_prompt(const char *prompt, int min_value, int max_value, int *value_out)
{
    char line[32];
    char *end = NULL;
    long value;

    xil_printf("%s", prompt);
    read_line(line, sizeof(line));

    value = strtol(line, &end, 0);
    if (end == line || *end != '\0') {
        xil_printf("Invalid number. No register write performed.\n\r");
        return 0;
    }

    if (value < min_value) {
        value = min_value;
    } else if (value > max_value) {
        value = max_value;
    }

    *value_out = (int)value;
    return 1;
}

static void write_control(void)
{
    effect_regs[EFFECT_REG_CONTROL] = control_shadow;
}

static void reset_effects_to_bypass(void)
{
    control_shadow = 0;
    effect_regs[EFFECT_REG_CONTROL] = control_shadow;
    effect_regs[EFFECT_REG_GAIN_Q2_14] = 0x00004000U;
    effect_regs[EFFECT_REG_CLIP] = 0x007FFFFFU;
    effect_regs[EFFECT_REG_DELAY] = 0x00000400U;
    effect_regs[EFFECT_REG_MIX_FEEDBACK] = 0x00000000U;
}

static void print_settings(void)
{
    xil_printf("\n\rCurrent Lab 4 settings:\n\r");
    xil_printf("  DDS left phase increment : %lu\n\r", dds_regs[0]);
    xil_printf("  DDS right phase increment: %lu\n\r", dds_regs[1]);
    xil_printf("  CONTROL                  : 0x%08lx\n\r", effect_regs[EFFECT_REG_CONTROL]);
    xil_printf("  FIR enable               : %lu\n\r", (control_shadow & CONTROL_FIR_ENABLE_MASK) ? 1U : 0U);
    xil_printf("  FIR select               : %lu\n\r", (control_shadow >> CONTROL_FIR_SELECT_SHIFT) & 0x3U);
    xil_printf("  Effect enable            : %lu\n\r", (control_shadow & CONTROL_GLOBAL_ENABLE_MASK) ? 1U : 0U);
    xil_printf("  Effect select            : %lu\n\r", (control_shadow >> CONTROL_EFFECT_SELECT_SHIFT) & 0x7U);
    xil_printf("  Gain Q2.14               : 0x%08lx\n\r", effect_regs[EFFECT_REG_GAIN_Q2_14]);
    xil_printf("  Clip threshold           : 0x%06lx\n\r", effect_regs[EFFECT_REG_CLIP] & 0x00FFFFFFU);
    xil_printf("  Delay samples            : %lu\n\r", effect_regs[EFFECT_REG_DELAY] & 0xFFFFU);
    xil_printf("  Mix/feedback/depth/rate  : 0x%08lx\n\r\n\r", effect_regs[EFFECT_REG_MIX_FEEDBACK]);
}

static void print_menu(void)
{
    xil_printf("---------------------------------------------\n\r");
    xil_printf("Lab 4 Audio Effects Menu\n\r");
    xil_printf("1. Set DDS phase increment\n\r");
    xil_printf("2. Select FIR filter (0 LPF, 1 HPF, 2 BPF, 3 BSF)\n\r");
    xil_printf("3. Enable/disable FIR\n\r");
    xil_printf("4. Select effect (0 passthrough, 1 distortion/gain, 2 echo, 3 tremolo)\n\r");
    xil_printf("5. Set gain Q2.14 (0x4000 = 1.0x)\n\r");
    xil_printf("6. Set clip threshold (1 to 8388607)\n\r");
    xil_printf("7. Set delay length in samples (0 to 16383)\n\r");
    xil_printf("8. Set wet mix and feedback Q1.15 (0 to 32767)\n\r");
    xil_printf("9. Set smooth tremolo depth Q1.15 and rate step\n\r");
    xil_printf("p. Print current settings\n\r");
    xil_printf("r. Reset to bypass defaults\n\r");
    xil_printf("q. Quit\n\r");
    xil_printf("---------------------------------------------\n\r");
}

static void menu_loop(void)
{
    char choice[8];
    int value = 0;
    int value2 = 0;

    flush_uart();
    dds_regs[0] = 11;
    dds_regs[1] = 89;
    reset_effects_to_bypass();

    print_menu();

    while (1) {
        xil_printf("Choice: ");
        read_line(choice, sizeof(choice));

        switch (choice[0]) {
        case '1':
            if (read_int_prompt("DDS register (0 left, 1 right): ", 0, 1, &value) &&
                read_int_prompt("Phase increment (0 to 4095): ", 0, 4095, &value2)) {
                dds_regs[value] = (u32)value2;
                xil_printf("Wrote DDS register %d = %d\n\r", value, value2);
            }
            break;

        case '2':
            if (read_int_prompt("FIR select (0 LPF, 1 HPF, 2 BPF, 3 BSF): ", 0, 3, &value)) {
                control_shadow &= ~(0x3U << CONTROL_FIR_SELECT_SHIFT);
                control_shadow |= ((u32)value << CONTROL_FIR_SELECT_SHIFT);
                write_control();
                xil_printf("FIR select = %d\n\r", value);
            }
            break;

        case '3':
            if (read_int_prompt("FIR enable (0 off, 1 on): ", 0, 1, &value)) {
                if (value) {
                    control_shadow |= CONTROL_FIR_ENABLE_MASK;
                } else {
                    control_shadow &= ~CONTROL_FIR_ENABLE_MASK;
                }
                write_control();
                xil_printf("FIR enable = %d\n\r", value);
            }
            break;

        case '4':
            if (read_int_prompt("Effect select (0 passthrough, 1 distortion, 2 echo, 3 tremolo): ", 0, 3, &value)) {
                control_shadow &= ~(0x7U << CONTROL_EFFECT_SELECT_SHIFT);
                control_shadow |= ((u32)value << CONTROL_EFFECT_SELECT_SHIFT);
                if (value == EFFECT_PASSTHROUGH) {
                    control_shadow &= ~CONTROL_GLOBAL_ENABLE_MASK;
                } else {
                    control_shadow |= CONTROL_GLOBAL_ENABLE_MASK;
                }
                write_control();
                xil_printf("Effect select = %d\n\r", value);
            }
            break;

        case '9':
            if (read_int_prompt("Tremolo depth Q1.15 (0 to 32767): ", 0, 32767, &value) &&
                read_int_prompt("Tremolo rate step (8 slow, 32 medium, 128 fast): ", 0, 32767, &value2)) {
                effect_regs[EFFECT_REG_MIX_FEEDBACK] = ((u32)value2 << 16) | ((u32)value & 0xFFFFU);
                xil_printf("Tremolo depth = %d, rate step = %d\n\r", value, value2);
            }
            break;

        case '5':
            if (read_int_prompt("Gain Q2.14 decimal (0 to 131071, 16384=1.0x): ", 0, 131071, &value)) {
                effect_regs[EFFECT_REG_GAIN_Q2_14] = (u32)value;
                xil_printf("Gain Q2.14 = %d\n\r", value);
            }
            break;

        case '6':
            if (read_int_prompt("Clip threshold (1 to 8388607): ", 1, 8388607, &value)) {
                effect_regs[EFFECT_REG_CLIP] = (u32)value;
                xil_printf("Clip threshold = %d\n\r", value);
            }
            break;

        case '7':
            if (read_int_prompt("Delay samples (0 to 16383): ", 0, MAX_DELAY_SAMPLES, &value)) {
                effect_regs[EFFECT_REG_DELAY] = (u32)value;
                xil_printf("Delay samples = %d\n\r", value);
            }
            break;

        case '8':
            if (read_int_prompt("Wet mix Q1.15 (0 to 32767): ", 0, 32767, &value) &&
                read_int_prompt("Feedback Q1.15 (0 to 32767): ", 0, 32767, &value2)) {
                effect_regs[EFFECT_REG_MIX_FEEDBACK] = ((u32)value2 << 16) | ((u32)value & 0xFFFFU);
                xil_printf("Wet mix = %d, feedback = %d\n\r", value, value2);
            }
            break;

        case 'p':
        case 'P':
            print_settings();
            break;

        case 'r':
        case 'R':
            reset_effects_to_bypass();
            xil_printf("Reset effects to bypass defaults.\n\r");
            break;

        case 'q':
        case 'Q':
            xil_printf("Leaving menu idle.\n\r");
            return;

        default:
            print_menu();
            break;
        }
    }
}

static int configureUart(void)
{
    Config = XUartPs_LookupConfig(UART_DEVICE_ID);
    if (Config == NULL) {
        return XST_FAILURE;
    }
    XUartPs_CfgInitialize(&UartPs, Config, Config->BaseAddress);
    XUartPs_SetBaudRate(&UartPs, 115200);
    xil_printf("UART configured for user input.\n\r");
    return XST_SUCCESS;
}

int main(void)
{
    int Status;
    XTime tStart, tEnd;

    Status = fnInitInterruptController(&sIntc);
    if (Status != XST_SUCCESS) {
        xil_printf("Error initializing interrupts\n\r");
        return XST_FAILURE;
    }

    Status = fnInitIic(&sIic);
    if (Status != XST_SUCCESS) {
        xil_printf("Error initializing I2C controller\n\r");
        return XST_FAILURE;
    }

    Status = fnInitAudio();
    if (Status != XST_SUCCESS) {
        xil_printf("Audio initializing ERROR\n\r");
        return XST_FAILURE;
    }

    XTime_GetTime(&tStart);
    do {
        XTime_GetTime(&tEnd);
    } while ((tEnd - tStart) / (COUNTS_PER_SECOND / 10) < 20);

    Status = fnInitAudio();
    if (Status != XST_SUCCESS) {
        xil_printf("Audio initializing ERROR\n\r");
        return XST_FAILURE;
    }

    fnSetLineInput();
    fnEnableInterrupts(&sIntc, &ivt[0], sizeof(ivt) / sizeof(ivt[0]));

    xil_printf("Audio codec initialized.\n\r");

    Status = configureUart();
    if (Status != XST_SUCCESS) {
        xil_printf("UART initialization ERROR\n\r");
        return XST_FAILURE;
    }

    xil_printf("DDS base    : 0x%08lx\n\r", (u32)DDS_BASEADDR);
    xil_printf("Effect base : 0x%08lx\n\r", (u32)EFFECT_BASEADDR);

    menu_loop();

    xil_printf("End of test\n\r");
    return XST_SUCCESS;
}
