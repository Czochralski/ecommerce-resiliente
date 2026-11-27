package br.com.ecommerce.catalogo.repository;

import br.com.ecommerce.catalogo.model.Produto;
import org.springframework.stereotype.Repository;

import java.math.BigDecimal;
import java.util.Comparator;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Repositório em memória (o foco do desafio é resiliência, não persistência).
 */
@Repository
public class ProdutoRepository {

    private final Map<Long, Produto> produtos = new ConcurrentHashMap<>();

    public ProdutoRepository() {
        salvar(new Produto(1L, "Notebook Gamer 15\"", "Ryzen 7, 16GB RAM, RTX 4060", "Informática", new BigDecimal("6499.90"), 12, 2.3));
        salvar(new Produto(2L, "Smartphone 5G 256GB", "Tela AMOLED 6.7\", câmera 108MP", "Celulares", new BigDecimal("2899.00"), 40, 0.25));
        salvar(new Produto(3L, "Fone Bluetooth ANC", "Cancelamento ativo de ruído, 30h de bateria", "Áudio", new BigDecimal("599.90"), 85, 0.3));
        salvar(new Produto(4L, "Monitor 27\" 144Hz", "IPS, QHD, 1ms", "Informática", new BigDecimal("1799.00"), 20, 5.8));
        salvar(new Produto(5L, "Cafeteira Expresso", "15 bar, reservatório de 1,5L", "Eletroportáteis", new BigDecimal("899.90"), 30, 4.1));
        salvar(new Produto(6L, "Livro: Arquitetura de Microsserviços", "Padrões de resiliência na prática", "Livros", new BigDecimal("129.90"), 150, 0.6));
    }

    public List<Produto> listar() {
        return produtos.values().stream()
                .sorted(Comparator.comparing(Produto::getId))
                .toList();
    }

    public Optional<Produto> buscar(Long id) {
        return Optional.ofNullable(produtos.get(id));
    }

    private void salvar(Produto produto) {
        produtos.put(produto.getId(), produto);
    }
}
