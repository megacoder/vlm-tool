# ============================================================================
# Makefile — Build and test x86_64 Linux assembly implementation of vlm-tool
# ============================================================================

CC       ?= gcc
ASFLAGS  ?= -g
LDFLAGS  ?= -Wl,-z,noexecstack
LDLIBS   ?= -lm

BUILD_DIR := build
TARGET    := vlm-tool
UNIT_BIN  := tests/unit_tests

LIB_SRCS := \
	src/xprintf.s \
	src/pool.s \
	src/utils.s \
	src/builtins.s \
	src/stanzas.s \
	src/post_process.s \
	src/vlm_tool.s

MAIN_SRC := src/main.s

LIB_OBJS := $(patsubst src/%.s,$(BUILD_DIR)/%.o,$(LIB_SRCS))
MAIN_OBJ := $(BUILD_DIR)/main.o

PREFIX   ?= /usr/local
BINDIR   ?= $(PREFIX)/bin
MANDIR   ?= $(PREFIX)/share/man/man1

.PHONY: all test unit-test e2e-test install clean

all: $(TARGET)

$(BUILD_DIR):
	@mkdir -p $(BUILD_DIR)

$(BUILD_DIR)/%.o: src/%.s src/defs.inc | $(BUILD_DIR)
	$(CC) $(ASFLAGS) -c -o $@ $<

$(TARGET): $(LIB_OBJS) $(MAIN_OBJ)
	$(CC) $(LDFLAGS) -o $@ $^ $(LDLIBS)

$(UNIT_BIN): tests/unit_tests.c $(LIB_OBJS)
	$(CC) -std=gnu11 -Wall -Wextra -Werror -g $(LDFLAGS) -o $@ $^ $(LDLIBS)

unit-test: $(UNIT_BIN)
	./$(UNIT_BIN)

e2e-test: $(TARGET)
	bash tests/e2e_tests.sh ./$(TARGET)

test: unit-test e2e-test

install: $(TARGET)
	install -d $(DESTDIR)$(BINDIR) $(DESTDIR)$(MANDIR)
	install -m 0755 $(TARGET) $(DESTDIR)$(BINDIR)/$(TARGET)
	install -m 0644 vlm-tool.1 $(DESTDIR)$(MANDIR)/vlm-tool.1

clean:
	rm -rf $(BUILD_DIR) $(TARGET) $(UNIT_BIN)
