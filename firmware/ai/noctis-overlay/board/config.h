#ifndef _NOCTIS_BOARD_CONFIG_H_
#define _NOCTIS_BOARD_CONFIG_H_

#include <driver/gpio.h>

/* 16 kHz in and out (the I2S bus is shared, so they match): speech goes to the server at 16 kHz
 * anyway, so the microphone path needs no resampling, which otherwise runs non-stop */
#define AUDIO_INPUT_SAMPLE_RATE  16000
#define AUDIO_OUTPUT_SAMPLE_RATE 16000

#define AUDIO_INPUT_REFERENCE    false /* keep AEC off to match CONFIG_USE_DEVICE_AEC=n; frees ~14 KB internal RAM */

#define AUDIO_I2S_GPIO_MCLK GPIO_NUM_5
#define AUDIO_I2S_GPIO_WS GPIO_NUM_7
#define AUDIO_I2S_GPIO_BCLK GPIO_NUM_16
#define AUDIO_I2S_GPIO_DIN  GPIO_NUM_15
#define AUDIO_I2S_GPIO_DOUT GPIO_NUM_6

#define AUDIO_CODEC_PA_PIN       GPIO_NUM_NC
#define AUDIO_CODEC_I2C_SDA_PIN  GPIO_NUM_47
#define AUDIO_CODEC_I2C_SCL_PIN  GPIO_NUM_48
#define AUDIO_CODEC_ES8311_ADDR  ES8311_CODEC_DEFAULT_ADDR
#define AUDIO_CODEC_ES7210_ADDR  ES7210_CODEC_DEFAULT_ADDR

#define I2C_ADDRESS         ESP_IO_EXPANDER_I2C_TCA9554_ADDRESS_000
#define BOOT_BUTTON_GPIO        GPIO_NUM_0

#define BSP_LCD_VSYNC     (GPIO_NUM_3)
#define BSP_LCD_HSYNC     (GPIO_NUM_46)
#define BSP_LCD_DE        (GPIO_NUM_17)
#define BSP_LCD_PCLK      (GPIO_NUM_9)
#define BSP_LCD_DISP      (GPIO_NUM_NC)
#define BSP_LCD_DATA0     (GPIO_NUM_40)
#define BSP_LCD_DATA1     (GPIO_NUM_41)
#define BSP_LCD_DATA2     (GPIO_NUM_42)
#define BSP_LCD_DATA3     (GPIO_NUM_2)
#define BSP_LCD_DATA4     (GPIO_NUM_1)
#define BSP_LCD_DATA5     (GPIO_NUM_21)
#define BSP_LCD_DATA6     (GPIO_NUM_8)
#define BSP_LCD_DATA7     (GPIO_NUM_18)
#define BSP_LCD_DATA8     (GPIO_NUM_45)
#define BSP_LCD_DATA9     (GPIO_NUM_38)
#define BSP_LCD_DATA10    (GPIO_NUM_39)
#define BSP_LCD_DATA11    (GPIO_NUM_10)
#define BSP_LCD_DATA12    (GPIO_NUM_11)
#define BSP_LCD_DATA13    (GPIO_NUM_12)
#define BSP_LCD_DATA14    (GPIO_NUM_13)
#define BSP_LCD_DATA15    (GPIO_NUM_14)

#define BSP_LCD_IO_SPI_CS (IO_EXPANDER_PIN_NUM_0)
#define BSP_LCD_IO_SPI_SCL (IO_EXPANDER_PIN_NUM_2)
#define BSP_LCD_IO_SPI_SDA (IO_EXPANDER_PIN_NUM_1)

#define DISPLAY_WIDTH   480
#define DISPLAY_HEIGHT  480
#define DISPLAY_PCLK_HZ 12000000   /* 45.2 Hz (no IPS flicker); 867 us wire budget with atomic pos_px==0 latch */

#define DISPLAY_SWAP_XY false
#define DISPLAY_MIRROR_X false
#define DISPLAY_MIRROR_Y false

#define DISPLAY_OFFSET_X  0
#define DISPLAY_OFFSET_Y  0

#define DISPLAY_BACKLIGHT_PIN GPIO_NUM_4
#define DISPLAY_BACKLIGHT_OUTPUT_INVERT true

/* NOCTIS hub: v10 drives the motor from a PCA9536 (IO0 -> AO3400 gate) and gives IO19/IO20 to the back USB-C;
   v9 drives it straight from IO19 (the native USB D- pin — WARNING: driving IO19 detaches native USB D-,
   so Hub v9 cannot use native USB CDC/JTAG while the motor is enabled; flash/debug via CH343 UART).
   RTC note: the Waveshare 4B PCF85063 has no onboard backup battery/supercap by default, so power loss
   resets wall time until Wi-Fi/SNTP or paired phone sync restores it (unless a coin cell/supercap is fitted). */
#define HUB_MOTOR_EXP_ADDR  0x41          /* PCA9536 on hub v10 */
#define HUB_MOTOR_GPIO      GPIO_NUM_19   /* hub v9 only (conflicts with native USB D-) */
#define RTC_I2C_ADDR        0x51          /* PCF85063 on the Waveshare board */
#ifndef NOCTIS_TZ
#define NOCTIS_TZ           "UTC0"        /* safe neutral default; full POSIX TZ with DST rules loaded from sync/config */
#endif

#endif // _NOCTIS_BOARD_CONFIG_H_
