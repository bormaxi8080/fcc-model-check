class FccModelCheck < Formula
  include Language::Python::Virtualenv

  desc "Check Free Claude Code routes and NVIDIA models"
  homepage "https://github.com/bormaxi8080/fcc-model-check"
  url "https://github.com/bormaxi8080/fcc-model-check/releases/download/v1.24.0/fcc-model-check.sh"
  version "1.24.0"
  sha256 "cd5e65f7f890ecba77a7389e0397eeb478603aa7da9692ee00cb6fc7a0951554"
  license "MIT"

  depends_on "jq"
  depends_on "python@3.13"

  resource "python-dotenv" do
    url "https://files.pythonhosted.org/packages/f0/26/19cadc79a718c5edbec86fd4919a6b6d3f681039a2f6d66d14be94e75fb9/python_dotenv-1.2.1.tar.gz"
    sha256 "42667e897e16ab0d66954af0e60a9caa94f0fd4ecf3aaf6d2d260eec1aa36ad6"
  end

  def install
    venv = virtualenv_create(libexec, "python3.13")
    venv.pip_install resources
    libexec.install "fcc-model-check.sh"
    chmod 0755, libexec/"fcc-model-check.sh"
    (bin/"fcc-model-check").write_env_script libexec/"fcc-model-check.sh",
      PYTHON_BIN: libexec/"bin/python"
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/fcc-model-check --version")
  end
end
