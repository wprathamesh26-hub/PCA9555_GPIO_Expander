Overview
This project focuses on the RTL design and functional simulation of the PCA9555 (16-bit I2C-bus GPIO Expander) using Verilog HDL.

The PCA9555 is an I2C-based device that provides 16 additional general-purpose input/output (GPIO) pins through a two-wire serial interface consisting of SDA (Serial Data) and SCL (Serial Clock).

The project aims to understand and implement the internal working of an I2C slave device, including serial communication, register operations, GPIO control, and interrupt generation.

Features

16-bit General Purpose Input/Output (GPIO).

I2C serial communication interface.

START and STOP condition detection.

I2C slave address detection.

Serial-to-parallel data conversion using a receive shift register.

Register read and write operations.

GPIO input and output control.

Interrupt generation and handling.

Functional verification using a Verilog testbench.

Simulation and waveform analysis using ModelSim.

Architecture

The design is divided into functional blocks that work together to implement the PCA9555 operation.

Major functional blocks include:

START/STOP Detection: Detects I2C START and STOP conditions from SDA and SCL signals.

I2C Communication: Handles communication between the master and slave.

RX Shift Register: Receives serial data from SDA and converts it into parallel data.

Address Detection: Checks whether the received slave address matches the configured device address.

Register Control: Handles register selection and read/write operations.

GPIO Control: Manages the 16 GPIO pins as inputs or outputs.

Interrupt Logic: Generates an interrupt when the supported input conditions occur.

Repository Structure

pca9555_gpio_expander/
│
├── RTL/
│   ├── pca9555.v
│   └── [Other RTL module files]
│
├── Testbench/
│   └── tb_pca9555.v
│
└── README.md

Tools and Technologies

Tool / Technology

Purpose

Verilog HDL

RTL design

ModelSim Intel FPGA Edition

Compilation and simulation

Testbench

Functional verification

GitHub

Source code management

Simulation

The RTL design and testbench can be compiled and simulated using ModelSim.

Steps

Open ModelSim.

Create or select a working library.

Compile all RTL design files.

Compile the testbench.

Load the testbench as the simulation top module.

Add the required signals to the Wave window.

Run the simulation.

Observe the I2C communication, GPIO signals, register operations, and interrupt behaviour.
Verification

The testbench is used to verify the functional behaviour of the PCA9555 design.

The verification includes:

I2C START and STOP conditions.

Slave address recognition.

Data transmission and reception.

Register read and write operations.

GPIO input and output functionality.

Interrupt generation and clearing.

I2C ACK/NACK behaviour.

Simulation Results: Add your final verified test count and error count here after running the final version of your RTL and testbench.

Learning Outcomes

Through this project, I explored:

I2C communication protocol.

Verilog RTL design and modular architecture.

Finite State Machine (FSM) concepts.

Serial-to-parallel data conversion.

Register-based peripheral design.

GPIO interfacing.

Interrupt handling.

Functional simulation and waveform analysis.

References

NXP Semiconductors – PCA9555 Datasheet.

Verilog HDL documentation.

ModelSim simulation documentation.

Author
Prathamesh Wagh
B.Tech – VLSI Design and Technology
