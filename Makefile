# Pascade compiler - build, test, clean.
#
#   make          build build/pascade
#   make test     build, then run the whole test suite
#   make examples build every example into build/html/
#   make clean    remove build/

FPC      ?= fpc
FPCFLAGS := -Mdelphi -O1 -g- -FEbuild -FUbuild \
		-Fusrc -Fusrc/common -Fusrc/lexer -Fusrc/parser \
		-Fusrc/checker -Fusrc/codegen -Fusrc/output \
		-Fisrc/parser

SRC := $(wildcard src/*.pas src/*/*.pas src/*/*.inc)
RUNTIME := runtime/runtime.js runtime/runtime.css runtime/page.html

.PHONY: all test examples clean

all: build/pascade

build/embed: tools/embed.pas
	@mkdir -p build
	$(FPC) $(FPCFLAGS) -obuild/embed tools/embed.pas

# The runtime is baked into the compiler as unit PRuntime.
build/PRuntime.pas: $(RUNTIME) build/embed
	build/embed runtime/runtime.js runtime/runtime.css runtime/page.html build/PRuntime.pas

build/PRuntime.ppu: build/PRuntime.pas
	$(FPC) $(FPCFLAGS) build/PRuntime.pas

build/pascade: $(SRC) build/PRuntime.ppu
	$(FPC) $(FPCFLAGS) -obuild/pascade src/pascade.pas

test: build/pascade
	bash tests/run.sh

examples: build/pascade
	@mkdir -p build/html
	for f in examples/tour.pcd examples/fibonacci.pcd examples/counter.pcd \
	         examples/todo.pcd examples/calculator.pcd; do \
	 	echo "== $$f"; build/pascade build $$f -o build/html/$$(basename $$f .pcd).html || exit 1; \
	done

clean:
	rm -rf build
