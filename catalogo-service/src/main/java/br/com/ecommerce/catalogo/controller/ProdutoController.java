package br.com.ecommerce.catalogo.controller;

import br.com.ecommerce.catalogo.chaos.ChaosService;
import br.com.ecommerce.catalogo.model.Produto;
import br.com.ecommerce.catalogo.repository.ProdutoRepository;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

import java.util.List;

@Slf4j
@RestController
@RequestMapping("/produtos")
@RequiredArgsConstructor
public class ProdutoController {

    private final ProdutoRepository repository;
    private final ChaosService chaosService;

    @GetMapping
    public List<Produto> listar() {
        chaosService.aplicar("listarProdutos");
        List<Produto> produtos = repository.listar();
        log.info("Listando {} produtos", produtos.size());
        return produtos;
    }

    @GetMapping("/{id}")
    public Produto buscar(@PathVariable Long id) {
        chaosService.aplicar("buscarProduto");
        return repository.buscar(id)
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Produto " + id + " não encontrado"));
    }
}
