1. **Your environment:** Fedora Linux, CLI build tools (`mvn`, `cmake`+`ninja`, `npm`/`vite`, `git`), lightweight VS Code viewer.
2. **Code quality bar:** Language versions (Java 25 / Spring Boot 4, C++20/23 RAII, strict TypeScript—no `any`, `import type`), JUnit 5 tests for behavior changes.
3. **Patch/Delivery format (crucial!):**
   - For small/medium edits to existing files: output `git apply --recount << 'EOF' ... EOF`.
   - For new files or full rewrites: output `cat << 'EOF' > path/to/file ... EOF`.
   - Deliver **one logical step at a time** and end with the exact verification command (`mvn test`, `git diff`, etc.).
4. **Doc hygiene rule:** *"Only document implemented behavior in `AI_ARCHITECTURE.md`; flag updates needed to `AI_ARCHITECTURE.md` or `README.md` when code changes."*